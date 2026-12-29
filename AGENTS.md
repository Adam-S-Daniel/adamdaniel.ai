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

Personal website and blog for Adam Daniel (Freelance AI Engineer). Jekyll static site with Decap CMS, AWS OAuth proxy, and PR preview environments. Long-form detail behind several rules below: [`docs/agents-notes/agents-md-detail.md`](docs/agents-notes/agents-md-detail.md).

## Test-Driven Design

- **Red-green TDD.** Write a failing test first, then make it pass, then refactor. Always.
- **Never bypass the UI in a UI test.** A spec that validates what an editor's click does (Decap admin, the deploy-status pill, the publish-via-auto-merge shim from the editor's POV) MUST use the real UI, never the underlying API (`page.evaluate(fetch(...))` against GitHub, the shim's `__callMerge`, peeking at workflow runs / PR state instead of the user-visible signal). The real-network specs (`cms-publish-loop*`, `cms-delete-published`) must keep covering the Decap-UI-driven chain end-to-end; the one carve-out is route-mocked `publish-via-auto-merge-browser.spec.js`.
- **No back doors in the spec body; setup/cleanup MAY use the GitHub API for fixture LIFECYCLE** (`cms-fixture-pr.js`'s `seedFixtureViaPr` / `removeFixtureViaPr`, the existence-only `afterAll` delete of an ephemeral post). The spec's own forward (and any backward) leg must drive the real Decap chain: Save → Status:Ready / `cms/ready` → auto-merge → deploy. → read [`docs/TESTING.md`](docs/TESTING.md) § "Test-Driven Design and the UI-test boundary" before adding an API call to a spec.

## Architecture

```text
Production:   adamdaniel.ai                     → CloudFront → S3
Preview:      preview-pr${N}.adamdaniel.ai      → CloudFront → S3 (/pr-${N}/)
CMS:          admin.adamdaniel.ai               → Decap CMS → GitHub App sign-in → Lambda
              (adamdaniel.ai/admin/ redirects there)
```

CloudFront Functions map `Host: preview-pr${N}...` to the S3 prefix `/pr-${N}/` and back, so preview and prod share one root-relative URL structure (no `/pr-N/` in any visible URL); see the **preview-environments** skill.

**Sign-in is a GitHub App, not an OAuth App** (there is none): `adamdaniel-ai-cms-signin`, installed on this repo only, brokered by the Lambda stack `adamdaniel-ai-oauth-proxy`; the editor is served from `https://admin.adamdaniel.ai` (`cms.admin_origin` in `_config.yml`). Permission set: cms-platform's [`docs/ADMIN-AUTH-SECURITY.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/ADMIN-AUTH-SECURITY.md#github-app-sign-in-516).

**`admin/` is GEM-DELIVERED; do not re-vendor the machinery** (a copy would shadow the gem and drift). The Decap admin UI and `config*.base.yml` ship in the `cms-platform-theme` gem (pinned in `Gemfile` / `platform.lock`) and are copied into `_site/admin/` at build time. This repo tracks only `admin/collections.site.yml` (template `admin/collections.site.yml.example`) and no `e2e/`; in-repo references to `admin/config*.yml` or `e2e/cms-*.spec.js` mean platform-owned files. Change the admin UI in **cms-platform** and ship a release; the gem bump lands via **`platform-bump.yml`**. → read [`docs/CMS-ADMIN.md`](docs/CMS-ADMIN.md) § "`admin/` is gem-delivered" first.

## Deeper references

Read the relevant doc before working in its area; the sections below say which. Also: [`docs/CONTENT_GUIDE.md`](docs/CONTENT_GUIDE.md) (editor-facing CMS walkthrough), [`docs/CONTRIBUTOR_CAPABILITIES.md`](docs/CONTRIBUTOR_CAPABILITIES.md) (capabilities mapped to the specs that prove them), [`docs/decisions/`](docs/decisions/) (ADRs; its README says the format and when to add one).

## Environment / WSL

- **Do NOT run `sudo` in the non-interactive shell** (no password prompt is available). Output the `sudo` commands for the user to run in their own terminal.

## Key commands

**Check out the platform e2e harness before running any Playwright command locally.** This repo has no root `package.json`: check `Adam-S-Daniel/cms-platform` out at `platform.lock`'s `platform_ref` into `.cms-platform/`, `npm ci` in `.cms-platform/e2e`, and run Playwright FROM there with `SITE_ROOT` pointing at this repo. `scripts/setup-test-environment.sh` does not do that checkout and calls `sudo`, so hand it to the user to run.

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

In a sandboxed / Claude-Code-web session the admin (`@admin-read` / `@admin-write`) lane needs two workarounds (rbenv `jekyll` shim, WebKit `.so`s): see [`docs/TESTING.md`](docs/TESTING.md) § "Sandboxed-shell gotchas for the admin e2e lane".

## GitHub Actions secrets

The AWS deploy secrets (`AWS_ROLE_ARN`, `AWS_PREVIEW_ROLE_ARN`, `PRODUCTION_CLOUDFRONT_ID`, `PREVIEW_CLOUDFRONT_ID`), `CMS_E2E_PAT`, the CMS automation App and the repository variables are provisioned as on every platform site: read cms-platform's [`docs/CONSUMER-PROVISIONING.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONSUMER-PROVISIONING.md). Specific to this site (both used by the thin `cross-post.yml` caller, both optional: unset skips that leg with a `::warning::`):

| Secret | Source |
| --- | --- |
| `MASTODON_ACCESS_TOKEN` | hachyderm.io → Preferences → Development → New application, scopes `profile` + `read:statuses` + `write:statuses` (without `read:statuses` the leg fails) |
| `LINKEDIN_ACCESS_TOKEN` | LinkedIn developer portal token generator (app on a Company Page, products Share on LinkedIn + Sign In with LinkedIn using OpenID Connect), scopes `openid profile w_member_social`; lives 60 days, no refresh. Record its mint date in the repo **variable** `LINKEDIN_TOKEN_MINTED` (YYYY-MM-DD); the weekly run goes red from day 50. Rotate per the platform's `docs/CROSS-POSTING.md` § "Rotating the LinkedIn token" |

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

**Bootstrap template is PLATFORM-OWNED; do not re-vendor it.** `infrastructure/bootstrap/deploy.sh` is a thin wrapper that checks out `platform_repo` at `platform_ref` (from `platform.lock`) into `.cms-platform/` and delegates. Fix bootstrap infra **once in cms-platform**, never locally. The wrapper pins or defaults these, and a redeploy without them is harmful:

- **`CREATE_APEX_DNS_RECORDS=true`.** The apex/www A-records are stack-managed; without it a redeploy DELETES live apex DNS. Do NOT drop it.
- **`ADMIN_CSP_MODE=enforce`** (default). Roll back with `ADMIN_CSP_MODE=report-only bash infrastructure/bootstrap/deploy.sh`.
- **`ADMIN_DOMAIN` defaults to `admin.<apex>`.** Without it a redeploy would REMOVE the admin distribution, certificate and record. Do NOT drop it. Roll back with `ADMIN_DOMAIN= bash infrastructure/bootstrap/deploy.sh`.
- **`CREATE_OIDC_PROVIDER=false`.** The account's GitHub OIDC provider belongs to [aws-estate](https://github.com/Adam-S-Daniel/aws-estate/blob/main/docs/access-strategy.md)'s `github-oidc-provider` stack; `true` makes the deploy fail.

The wrapper does not source `site-params.env`, so step 4 of cms-platform's `docs/ADMIN-AUTH-SECURITY.md` does not apply here (deploy roles: its `docs/CONSUMER-PROVISIONING.md`, "Deploy roles"). Regression test for the wrapper's exports: `bash scripts/test-bootstrap-deploy-wrapper.sh`.

## Content model and live preview

→ read [`docs/CMS-ADMIN.md`](docs/CMS-ADMIN.md) before adding a field, changing a collection (Posts, Tags, Tools, Pages, `_e2e/`; Projects is off via `base_collections` in `_config.yml`), or touching the Tools section, the live preview, the posts-list dashboard, mobile admin CSS, the HTML-embed widget seam, any admin-loaded script or the preview layout. Admin scripts are load-order-sensitive (e.g. `live-url-derive.js` → `live-url-banner.js` → `native-preview-href.js` → `posts-list-enhance.js`). Skills: **embeddable-tool-pages** (new tool), **browser-testing**, **admin-config-render**.

## Analytics

CloudWatch RUM (`infrastructure/rum/`, [`ANALYTICS_SETUP.md`](ANALYTICS_SETUP.md)) stays silent unless `JEKYLL_ENV=production` and `site.analytics.cloudwatch_rum.app_monitor_id` are both set; its IDs are non-sensitive and live in `_config.yml`, not secrets. The cookieless analytics at `/admin/analytics/` is a separate, platform-owned system: read cms-platform's [`docs/SITE-ANALYTICS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/SITE-ANALYTICS.md).

## Code quality

- **No lint toolchain here, by decision: don't re-add a root `package.json`, lockfile or lint configs** (reason: [`docs/TESTING.md`](docs/TESTING.md) § "Code quality"; if a lint is ever wanted, the platform's **code-quality** skill is the reference).
- **Line width is 100 columns** (`.editorconfig` hint); Markdown and YAML opt out. A new code language gets its formatter set to 100.
- The pre-commit `scripts/lint-staged.sh` is effectively inert here; bypass one commit with `SKIP_LINT_STAGED=1`.
- **Parse structured formats with a real parser; never hand-roll.** Anything reading a workflow, an `action.yml` or Decap/Jekyll config YAML uses a real parser (the [`yaml`](https://www.npmjs.com/package/yaml) library in JS, `YAML.safe_load_file(..., aliases: true)` in Ruby), never a regex or line-scanner (workflows accept YAML anchors).

## CI / GitHub Actions

- **Validate workflow / composite-action YAML before committing:** quote `description` and other strings with special characters, and parse the file with the [`yaml`](https://www.npmjs.com/package/yaml) library or `yamllint`; never eyeball it.
- **No `actions.lock` in this repo; do not add one** ([ADR 0024](https://github.com/Adam-S-Daniel/_agent-guidance/blob/main/docs/decisions/0024-actions-pin-through-lockfiles.md)). Despite the fleet guidance's lockfile form, pin with full SHAs, except cross-repo refs to cms-platform reusables, which stay on its release tag `@vX.Y.Z`, never a SHA. Why: cms-platform's [`AGENTS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/AGENTS.md), "No `actions.lock` here or in either consumer".

## Workflows, prod loops and E2E

Every workflow is a thin caller of a cms-platform reusable. **No workflow has an `on: schedule`; crons are in `.github/scheduler.yml`.** Every `pull_request`/`push` workflow filters on its salient paths, or for a required check runs always and skips early (a missing check blocks every merge). A green `e2e / e2e` on a docs-only or content-only PR can mean no test ran, by design. This repo tracks no specs.

- → read [`docs/WORKFLOWS.md`](docs/WORKFLOWS.md) before adding a workflow or trigger, changing a `paths:`/`paths-ignore:` list or branch protection, finding where a cron lives, debugging a required check, triaging a stuck/failing run (also cms-platform's [`docs/STUCK-PR-TRIAGE.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/STUCK-PR-TRIAGE.md)), adding a Playwright-running workflow or failure-comment marker, or touching loop triggers / adding a self-triggering workflow.
- → read [`docs/CI-INVARIANTS.md`](docs/CI-INVARIANTS.md) before touching a prod publish loop, a deploy wait, a public-content crawl exclusion, or a required check asserting a `main`-state invariant or a harness baseline-restore safety net. Its lint-locked flakiness guards say "do NOT undo this".
- → read [`docs/TESTING.md`](docs/TESTING.md) before adding a test or running the harness here.
- Skills: **editorial-label-audit**, **post-failure-comment**, **platform-release-and-bump**, **ci-watcher-loops**, **browser-testing**.

## Preview environment flow

1. PR opened → Jekyll builds at root (no baseurl) → sync to `s3://adamdaniel-ai-previews/pr-{N}/`
2. CloudFront invalidated at `/pr-{N}/*` (what the viewer-request Function rewrites to)
3. Bot comments `https://preview-pr{N}.adamdaniel.ai/`
4. PR closed → S3 files deleted, CloudFront invalidated, comment updated to "cleaned up"

## Skills

**This consumer vendors no platform skills; do NOT re-vendor them.** cms-platform publishes them as the `cms-platform` bundle in the `agentskills` marketplace; ephemeral sessions install from the committed `skills.lock` via the `skills-bootstrap` SessionStart hook (a no-op on durable machines).

- `skills.lock` pins commits, so it does not self-update: regenerate with `agentskills`' `scripts/generate_skills_lock.py` (`--check-current` reports the gap). Bumping `platform_ref` does NOT move it.
- That hook's SessionStart entry carries `timeout: 90`, not the sibling's `30` (its fetch budget is 60s).
- The one site-owned skill is `.claude/skills/embeddable-tool-pages/`; nothing syncs it.

→ read [`docs/SKILLS.md`](docs/SKILLS.md) before adding a skill pointer, regenerating the lock, or finding which bundle a skill ships in.
