# Workflows

What is specific to this site's GitHub Actions workflows: their triggers and path filters, the values each thin caller supplies, and the pointers to where cms-platform owns the machinery. Every workflow in [`.github/workflows/`](../.github/workflows/) is a thin caller of a cms-platform reusable (`uses: Adam-S-Daniel/cms-platform/.github/workflows/<name>.yml@<tag>`) that owns its trigger, `paths`/`paths-ignore`, `run-name` and the site's identity inputs; the logic lives in the platform. Read this before adding, renaming or re-scoping a workflow, or when a required check is missing or red and you need to know what is supposed to gate what.

For platform-owned behavior, read the platform's docs and skills rather than a copy here: [`docs/CI-INVARIANTS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CI-INVARIANTS.md), [`docs/OPERATIONS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/OPERATIONS.md), [`docs/CONTRIBUTING.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONTRIBUTING.md) and the [reusable workflows' README](https://github.com/Adam-S-Daniel/cms-platform/blob/main/.github/workflows/README.md).

## Workflow path-filtering rule

Every workflow that triggers on `pull_request` or `push` MUST filter on its salient paths — the files and directories whose changes can actually affect what the workflow does. The goal is "if nothing salient changed, the workflow either doesn't fire OR reports success immediately" — never burning runner minutes on a no-op, never blocking a merge by being absent.

1. Read what the workflow actually does — which files and directories does it consume, build, deploy or test?
2. Update `on.<event>.paths` (positive list) or `on.<event>.paths-ignore` (negative list) to match. Negative lists are usually shorter for site-wide workflows; positive lists for narrow ones.
3. When ADDING a step that touches a new part of the codebase, expand the path list. When RENAMING or MOVING files the workflow depends on, update the path list in the same commit.
4. A workflow that publishes a **required** status check cannot use workflow-level `paths:`/`paths-ignore:`: a skipped workflow emits no check run and the merge waits forever (the missing-check trap). Keep the trigger broad, decide salience in an early step (or pass the list to the reusable as an input), and let the job report success when nothing salient changed. The rule and its lint are in cms-platform's [`docs/CI-INVARIANTS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CI-INVARIANTS.md), "A required context has one publisher"; `preview-media.yml` and `e2e-tests.yml` here are working examples.

### Where the crons live

No workflow here has an `on: schedule` trigger. Every cron is an entry in [`.github/scheduler.yml`](../.github/scheduler.yml), which the fleet's workflow scheduler (aws-estate, `docs/scheduler.md` there) reads to dispatch the workflow on time; each such workflow keeps a `workflow_dispatch` trigger for it. A cron left in a workflow file would fire a second, late run. The crons are this site's to tune; `platform-bump` moved them out of the callers and seeds an entry for each new scheduled caller.

### Salient paths per workflow

This table covers the workflows that trigger on `pull_request` or `push`. The workflows that only run on `workflow_dispatch` (so on the scheduler) or on an event such as `workflow_run`, `repository_dispatch` or an issue or review comment are listed after it.

| Workflow | Trigger | Path-filtering mechanism | Salient paths |
| --- | --- | --- | --- |
| `agent-checks.yml` | `pull_request` types `[opened, edited, reopened, synchronize]` | **none, intentionally** — required check; the fleet runner checks every path the PR's commits touch. It declares `edited` because the PR-description rule must re-run when the description changes | n/a |
| `analytics-stacks.yml` | `push` (main), `workflow_dispatch` | `paths` (positive, push to main) | `platform.lock` (a platform bump merging). Not required |
| `cms-editorial-workflow.yml` | `pull_request` types `[opened, synchronize, labeled, auto_merge_disabled]` | **none, intentionally** — required check on every PR; the validation is cheap | n/a |
| `cms-media-roundtrip.yml` | `push` (main), `workflow_dispatch` | `paths` (positive, push to main) | Only the workflow's own file. Prod (`cms-publish-loop-prod.yml`) owns the shared infra paths on push; this loop covers them through its weekly run from `scheduler.yml` instead, keeping the real-prod loops' push-trigger paths disjoint (see "Real-prod loops" below) |
| `cms-publish-loop-host.yml` | `push` (main), `workflow_dispatch` | `paths` (positive, push to main) | The workflow's own file plus the three `_e2e/canary-{post,page,project}.md` fixtures — this loop's OWN canary surfaces only. Runs post-merge; recursion gated inside the platform reusable |
| `cms-publish-loop-prod.yml` | `push` (main), `workflow_dispatch` | `paths` (positive, push to main) | The workflow's own file, `admin/**`, `_config.yml`. Runs **post-merge**, not per-PR, because it drives a REAL prod mutation. Gated by repo var `PROD_PLAYGROUND_MODE == 'true'` |
| `cross-post.yml` | `push` (main), `workflow_dispatch` | `paths` (positive, push to main) | `_posts/**`, minus the prod-loop `2099-*` canaries and `*-e2e-*` fixtures. `workflow_dispatch` ignores `paths` and takes one `post_path` input for a backfill or re-run |
| `dependabot-auto-merge.yml` | `pull_request` | n/a (job-level `if: github.actor == 'dependabot[bot]'` skips for everyone else) | n/a |
| `deploy-preview.yml` | `pull_request` types `[opened, synchronize, reopened, closed]` | `paths`, **generated: do not edit by hand** | the same list as `deploy-production.yml` below, with its own workflow file. A pull request touching only filtered-out files builds no preview, so its close has none to tear down; if an earlier push did build one, the sweep in the next teardown run removes it |
| `deploy-production.yml` | `push` (main), `workflow_dispatch` | `paths`, **generated from `_config.yml` `exclude:`: do not edit by hand** | every file EXCEPT dotfiles and what `exclude:` lists, plus the unpublished files the build reads (`Gemfile`, `Gemfile.lock`, `platform.lock`, `.gitattributes`, `.ruby-version`, `.github/media-discovery.yml`, its own workflow file). After changing `exclude:`, run `node .cms-platform/e2e/deploy-paths.js --write --site .`; e2e fails while the two differ (cms-platform's `docs/OPERATIONS.md`, "What makes a site deploy"). `workflow_dispatch` ignores the filter and takes a `force_full_upload` input |
| `e2e-tests.yml` | `pull_request` types `[opened, synchronize, reopened]` | **none on the trigger, intentionally** — `e2e / e2e` is required. The caller passes the list as the reusable's `paths_ignore` input, and the job reports success without running a test when every changed path is on it | `README.md`, `AGENTS.md`, `CLAUDE.md`, `docs/**`, `infrastructure/**`, `oauth-proxy/**`, `LICENSE`, `.gitignore`, `.github/fleet-contributor-rules.md`. Past that the reusable runs the whole suite, one CI job per Playwright project (14 jobs); the per-project `e2e / project (<slot>)` contexts are informational |
| `label-non-decap-prs.yml` | `pull_request` types `[opened, reopened]`, `push` (main), `workflow_dispatch` | `pull_request`: **none, intentionally** — the decision keys off the PR's head ref, not its diff. `push`: `paths`, the workflow file only | Tags any PR NOT created by Decap with `not-decap-created` |
| `page-frame-live.yml` | `push` (main), `workflow_dispatch` | `paths` (positive, push to main) | The same `_posts/**` list as `cross-post.yml`, so every push that can cross-post has a run here to wait for. Not required |
| `parity-preview.yml` | `pull_request` types `[opened, synchronize, reopened]` | **none, intentionally** — required check on the always-run + early-skip pattern; the reusable reports success immediately when no `@parity-preview` spec applies | n/a — runs that spec subset against the PR's own `preview-pr<N>.adamdaniel.ai` surface |
| `platform-pin-consistency.yml` | `pull_request` types `[opened, synchronize, reopened]` | **`paths-ignore`, content subtrees only** — a version skew can be introduced by editing ANY pin-bearing file, so this is an ignore-list (fail open), never an allow-list. **`assets/**` is deliberately NOT ignored**: the checker reads the `preview-media` sentinel `assets/images/uploads/e2e-preview-media-probe.png`, which lives in the Decap `media_folder`, so a `cms/*` media upload can touch a pin-bearing path. Safe because its context, `pin-consistency / pin-consistency`, is **not required** | n/a |
| `platform-prerelease-guard.yml` | `pull_request` (base `main`) types `[opened, synchronize, reopened]` | **none, intentionally** — required; a stub twin would hand a content-only PR on an RC-pinned branch a synthetic pass | n/a |
| `preview-media.yml` | `pull_request` types `[opened, synchronize, reopened]` | **none, intentionally** — required check on the always-run + early-skip pattern; an early step detects media-salient changes and the job reports success immediately when none changed. On a media-salient PR it hard-fails if the `preview-pr<N>` surface is unreachable, which is the trap-safe way to require `deploy-preview` for those PRs | `assets/images/uploads/**` and the other media-salient paths the reusable lists (detected in-step, not via `paths:`) |
| `regression-review-reaper.yml` | `pull_request` types `[synchronize, closed]` | n/a (event-driven; rejects orphaned `regression-review` pending deployments via the API, skips fork PRs) | n/a |
| `secrets-scan.yml` | `pull_request`, `push` (main), `workflow_dispatch` | **none, intentionally** — gitleaks must scan the whole diff or history regardless of file type | n/a. The weekly full-history run comes from `scheduler.yml` |
| [`site-verify.yml`](../.github/workflows/site-verify.yml) | `pull_request` types `[opened, synchronize, reopened]` | **none, intentionally** — required `site-verify / site-verify` context. The verifier checks the whole built site, so every source path is salient | The platform reusable builds the site and runs [`scripts/verify-build-artifacts.rb`](../scripts/verify-build-artifacts.rb); details in [`TESTING.md`](TESTING.md) |
| `visual-regression.yml` | `pull_request` types `[opened, synchronize, reopened]` | **none — fires on every PR.** Content-only skip is decided INSIDE the platform reusable (`e2e/visual-regression-salient.js`), because a required gate cannot be path-filtered | n/a at the caller level |

Not in the table, because they have no `pull_request` or `push` trigger: `auto-resolve-newline-conflict.yml` (`workflow_run` after `cms-editorial-workflow`), `publish-watchdog-knock.yml` (`workflow_run`), `publish-watchdog.yml` (`repository_dispatch` from the knock), `privacy-comment-alert.yml` (issue, comment and review events), and the dispatch-only callers the scheduler runs: `analytics-rollup`, `canary-prod`, `cleanup-stale-fixture-branches`, `cms-automerge-nudge`, `cms-scheduled-publish-loop`, `dependabot-rearm-sweep`, `dev-hooks-sync`, `editorial-label-audit`, `media-discovery`, `oauth-proxy-build`, `publish-scheduled-posts`, `scheduled-run-health`, `sweep-stale-cms-prs` and `warm-e2e-apt-cache`. `platform-bump.yml` is `workflow_dispatch` only too, but the scheduler does not run it: cms-platform's `site-bump-when-quiet.yml` dispatches it after a release once the platform pipeline has been quiet.

When you add a new workflow, add it here in the same commit, and set `run-name:` per the grammar in [Workflow run naming](#workflow-run-naming). The test-selection view of the `e2e` lane is cms-platform's `docs/CONSUMER-COMPATIBILITY.md` and `docs/E2E-PARALLELISM.md`.

### Workflow run naming

Every workflow sets `run-name:` as line 2 (immediately after `name:`) so the Actions tab shows *what triggered each run* deterministically — independent of commit-message contents. `name:` identifies the *workflow* (static); `run-name:` titles the *run* and supports expressions. Without it, GitHub auto-titles runs from the trigger (push borrows the head commit, dispatch falls back to `name:`, PR borrows the PR title), so the same file gets inconsistent titles.

**Grammar:** `<trigger> — <context>`, em-dash separated. The run-name does **not** repeat the workflow name (the UI already shows it); it leads with the trigger. Building-block fragments (inline each — anchors can't cross files):

- PR — `format('PR #{0} — {1}', github.event.pull_request.number, github.event.pull_request.title)`
- push — `format('push — {0} @{1}', github.ref_name, github.actor)`
- manual — `format('manual — @{0}', github.actor)`
- scheduled — `format('scheduled — {0}', github.event.schedule)`
- chained — `format('chained — after {0} #{1}', github.event.workflow_run.name, github.event.workflow_run.run_number)`

A multi-event workflow branches *inside* the expression (it can't use `if:`, which isn't valid at top level): `cond && 'A' || cond2 && 'B' || fallback` (`&&` binds tighter than `||`; a final `|| github.event_name` keeps the title non-empty). Use the folded `>-` scalar for readability. Trim each file to only the events it actually declares.

**Quote single-line run-names that contain `#`.** The PR fragment embeds a `#` (`PR #{0}`); on a single-line plain scalar YAML treats ` #` as an inline comment and truncates the expression (actionlint then errors "unexpected EOF while lexing string literal", and GitHub renders the title wrong). Wrap such values in double quotes — `run-name: "${{ format('PR #{0} — {1}', …) }}"`. The folded `>-` form is immune (inside a block scalar `#` is literal), so multi-event run-names need no quoting.

**Context limit:** `run-name:` may reference **only** the `github` and `inputs` contexts — `vars`/`env`/`secrets`/`steps`/`jobs`/`runner` are unavailable, and it can't read job/step outputs. Dispatch inputs declared `type: boolean` arrive as real booleans, so `inputs.dry_run && ' — dry-run' || ''` works. Echoing attacker-controllable fields (e.g. a fork PR title) is safe — run-name is display-only text, never executed or rendered as markup.

The platform's `e2e/workflow-run-name.test.js` lint-locks this: every workflow must declare a non-empty, dynamic (`${{`) `run-name:`, and every multi-event workflow must branch on `github.event_name ==` / `github.event.action ==`.

## What each caller supplies

The platform owns each reusable's steps; read its header in [cms-platform's `.github/workflows/`](https://github.com/Adam-S-Daniel/cms-platform/tree/main/.github/workflows) for what it does. The site-specific values are below.

### `deploy-production.yml`

Push to `main` (path-filtered above) or `workflow_dispatch`. Supplies `apex_domain: adamdaniel.ai`, `prod_bucket: adamdaniel-ai-production` and the secrets `AWS_ROLE_ARN` and `PRODUCTION_CLOUDFRONT_ID`. The reusable builds Jekyll with `JEKYLL_ENV=production`, syncs to the bucket and invalidates CloudFront; its upload and cache-header behavior (including `force_full_upload`) is described in the reusable's header, not here. Queued deploys wait and never interrupt a live one.

### `deploy-preview.yml`

Supplies `apex_domain`, `preview_bucket: adamdaniel-ai-previews`, `bot_marker: adamdaniel-ai-preview-bot` (unique per site so two sites' bots never clobber comments) and `platform_ref`. Its `AWS_ROLE_ARN` is `secrets.AWS_PREVIEW_ROLE_ARN || secrets.AWS_ROLE_ARN`, so the preview role is used once the site sets that secret ([Deploy roles](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONSUMER-PROVISIONING.md#deploy-roles)); `PREVIEW_CLOUDFRONT_ID` picks the preview URL. The reusable deploys each PR to `s3://adamdaniel-ai-previews/pr-{N}/`, posts the preview URL comment, and tears the prefix down when the PR closes. The two "preview is ready" signals Decap and the deploy-status pill read, and the host-to-prefix mapping, are in the **preview-environments** skill; the one-paragraph summary is in `AGENTS.md`'s Architecture section.

### `cms-editorial-workflow.yml`

Required on every PR, no path filter. Job `validate-content` checks front matter and does a Jekyll build sanity check; on `opened` it creates the `cms/draft` and `cms/ready` labels and applies `cms/draft`. Job `auto-merge-when-ready` runs only when `cms/ready` is added and only after `validate-content` passes; it enables auto-merge, and the PR merges once the required checks pass. It uses `CMS_E2E_PAT` so the merge fires downstream workflows.

```text
CMS creates PR (branch: cms/<collection>/<slug>)
  → validate-content runs → adds cms/draft label
  → preview deployed at preview-pr{N}.adamdaniel.ai
  → visual regression video generated → posted as PR comment
  → editor reviews preview + regression video
  → editor (or admin) changes label: cms/draft → cms/ready → auto-merge enabled
  → reviewer approves visual regression (via dashboard or GitHub Actions) when it is gated
  → all checks pass → auto-merge fires → deploy-production triggers
```

**The persistent "adding labels to N of your Editorial Workflow entries" dialog** means an open `cms/*` PR is missing its `decap-cms/<status>` label. The daily `editorial-label-audit.yml` self-heals it; its diagnosis and manual fix are in the **editorial-label-audit** skill.

### `visual-regression.yml`

No caller-level path filter. The reusable screenshots every page on the PR and on production, computes the per-page pixel diff, builds the side-by-side video, uploads `regression.mp4` and `regression.json` to the PR's preview prefix and posts the stats comment (`<!-- adamdaniel-regression-bot -->`). The `/admin/reviews/` dashboard reads the same JSON. Its `approve-regression` job enters the `regression-review` GitHub Environment (required reviewers set in repo Settings → Environments) only when the build found visually different pages, and otherwise auto-passes, so the required `visual-regression / approve-regression` context always reports. Time spent waiting for approval does not count toward Actions minutes. `regression-review-reaper.yml` rejects the orphaned pending deployments a new push or a PR close leaves behind; its `CMS_E2E_PAT` must belong to a reviewer of that environment.

**Adding a new site-owned collection or top-level route.** The regression page universe is a scan of the built `_site/`, so a new section's pages are covered automatically. Expect the first PR that adds a new section's pages to stop at one manual `regression-review` approval, because prod answers 404 for a page it does not have yet and the page scores as new. Also re-check the table above for any `paths`/`paths-ignore` list that needs widening.

**Tool-sync PRs.** `assets/tools/**` and `_data/tool_sources/**` are non-salient in the platform's `e2e/visual-regression-salient.js`, so an update to an EXISTING tool auto-passes the gate; a new tool adds `_tools/<slug>.md`, which is salient, and gets the manual gate. See "Vendored-tool sync + previews" in [`CMS-ADMIN.md`](CMS-ADMIN.md).

### Real-prod loops: `cms-publish-loop-host.yml`, `cms-publish-loop-prod.yml`, `cms-media-roundtrip.yml`

These callers drive Decap end to end against production; the specs, helpers, recursion gate and the shared `prod-mutating-loop` concurrency lane are owned by cms-platform (its `docs/CI-INVARIANTS.md`, "E2E workflow matrix (ported)", its `docs/STUCK-PR-TRIAGE.md`, and the `ci-watcher-loops` skill). What is site-specific:

- **Schedule.** Weekly, one weekday each, from `scheduler.yml`: host Tuesday, `cms-scheduled-publish-loop.yml` Wednesday, media Thursday. A platform bump that touches the publish path also runs the host loop at once. `publish-scheduled-posts.yml`, which publishes real posts, keeps its own 15-minute schedule.
- **Gating.** `cms-publish-loop-prod.yml` runs on `push` to `main` with the paths above and on dispatch, and only when the repo variable `PROD_PLAYGROUND_MODE` equals `'true'` (Settings → Variables and secrets → Actions → Variables); setting it to anything else stops every run from mutating prod without a code change. It is not a PR context, so it is not a required check.
- **Keep the push path sets disjoint.** All real-prod loops serialize through one `prod-mutating-loop` concurrency group with `cancel-in-progress: false`, which holds an in-flight job but drops a co-arriving sibling. When two loops fire from one push to `main` the later one is silently evicted, which is why the host caller's `paths:` lists only its own canary surfaces and the media loop's lists only its own file. When editing any loop's `paths:`, keep the sets disjoint or the eviction returns.
- **Resting state.** The prod-mutate and media loops create and delete an ephemeral per-run post (`_posts/2099-12-31-e2e-{prod-mutate,media-roundtrip}-<runId>.md`), so a crashed run leaves at most one inert orphan that the daily `sweep-stale-cms-prs.yml` reaps.
- **A "stuck" loop** is almost always an older BLOCKED `cms/*` PR, not the workflow: `gh pr list --state open --search "head:cms"`, close the stale ones, then re-run. The full procedure is cms-platform's [`docs/STUCK-PR-TRIAGE.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/STUCK-PR-TRIAGE.md).

### `sweep-stale-cms-prs.yml`, `auto-resolve-newline-conflict.yml`

Thin callers; the tiers, allowlists and gates are in the reusable workflows' headers in cms-platform. `sweep-stale-cms-prs.yml` passes `threshold_hours` (6 on the scheduled path) and `dry_run` through from dispatch inputs. `auto-resolve-newline-conflict.yml` runs after `cms-editorial-workflow.yml` completes, and closes a Decap PR whose only diff against `main` is newline mangling.

### `e2e-tests.yml`

Delegates the whole Playwright suite to the platform reusable. Site inputs: `target: local` (a real `jekyll build` and `decap-server`), `prod_url`, `apex`, `browser: all`, `pr_number`, `prod_playground_mode` (from `PROD_PLAYGROUND_MODE`), `platform_ref` and the `paths_ignore` list above. `CMS_E2E_PAT` is optional: unset, preview discovery falls back to `GITHUB_TOKEN` and the real-lane CMS specs skip. Parallelism, worker counts and the apt `.deb` cache that `warm-e2e-apt-cache.yml` seeds are in cms-platform's [`docs/E2E-PARALLELISM.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/E2E-PARALLELISM.md); read it before re-tuning anything, and pass the reusable's `workers` input from this caller to dial workers down without a release.

**A green `e2e / e2e` on a content-only or ignored-paths-only PR means the job reported success without running a test**, by design; the PR classes that take that route are in cms-platform's [`docs/CONTENT-PUBLISH-LATENCY.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONTENT-PUBLISH-LATENCY.md).

### `secrets-scan.yml`

Runs gitleaks over the PR diff, or full history on a push and on the weekly run from `scheduler.yml`; it needs no secrets (a public personal-account repo needs no gitleaks license). The binary's version pin lives in the platform reusable. Allowlist known test fixtures in `.gitleaks.toml` rather than disabling the workflow. The same scan runs locally as a pre-commit guard (`scripts/secrets-scan.sh`, delivered and kept in sync by `dev-hooks-sync.yml`); bypass for an emergency with `SKIP_SECRETS_SCAN=1 git commit ...`, which CI still catches.

### `cross-post.yml`

A thin caller of the platform's `cross-post.yml` reusable; the reference is cms-platform's [`docs/CROSS-POSTING.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CROSS-POSTING.md). Site values: `prod_url: https://adamdaniel.ai`, `mastodon_instance: https://hachyderm.io` ([@superoutrigger](https://hachyderm.io/@superoutrigger)), `linkedin: true` (the profile that owns `LINKEDIN_ACCESS_TOKEN`), `substack: true` (publication [adamdanielai.substack.com](https://adamdanielai.substack.com), pasted by hand: Substack has no publish API, so copy the `.substack.md` content from the job summary or the `cross-post-<run_id>` artifact into a new draft). Not a required check. The weekly run from `scheduler.yml` (Mondays) only checks the LinkedIn token's age against the repo variable `LINKEDIN_TOKEN_MINTED`.

Dispatch inputs: `post_path` (required, one `_posts/*.md`), `dry_run` (default `true`, so a manual run never surprise-posts), `visibility` (`public`, `unlisted` or `direct`; Mastodon only) and `targets` (`all`, `mastodon`, `linkedin` or `substack`; re-run a failed leg on its own so the others are not posted twice, and check the LinkedIn profile before re-running `linkedin`). The secrets and how to mint and rotate them are in [`AGENTS.md`](../AGENTS.md#github-actions-secrets).

### `dependabot-auto-merge.yml` and `.github/dependabot.yml`

[`.github/dependabot.yml`](../.github/dependabot.yml) is the source of truth for what Dependabot watches here (its ecosystems, cooldown and groups); do not restate it in prose. The two decisions worth recording:

- **Dependabot ignores `cms-platform-theme` under `bundler` (cms-platform#242).** `platform-bump.yml` owns that gem's version and moves it atomically with `platform.lock`, the `Gemfile.lock` revision and every `uses:@<tag>` pin. Dependabot could only move the Gemfile half, so its bump was redundant or skewed; adamdaniel.ai#3076 once proposed a downgrade, `v0.1.80 → v0.1.75`. The ignore is deliberately unscoped, so it also suppresses security updates for that first-party git gem, which has no advisory entry.
- **Dependabot ignores every `Adam-S-Daniel/cms-platform/*` reference under `github-actions` (cms-platform#244).** That ecosystem treats each workflow file as its own dependency, so every PR moved one caller's pin and left the rest behind, which the platform's pin-consistency check exists to fail. `platform-bump.yml` is the sole writer of every platform version reference.

The auto-merge workflow only acts on `dependabot[bot]` PRs, requires the diff to touch only dependency-manifest and workflow paths (the allowlist is the platform's `check-dependabot-*` script; anything else disables auto-merge), and then enables GitHub's native auto-merge, so the merge waits for the required checks. It needs **Settings → General → Pull Requests → Allow auto-merge** enabled.

## Branch protection (`main`)

The live `main` ruleset is the `consumer-main` entry in cms-platform's [`repo-settings.yml`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/repo-settings.yml): PR-only, nine required status checks, no bypass actors. **Rulesets change only through a PR to that file plus a human running `node scripts/audit-repo-settings.js --fix --yes` there** (cms-platform's `AGENTS.md`, "Conventions"); do not PUT this repo's checked-in `.github/rulesets/main.json`, which is an outdated snapshot kept for `.githooks/workflow-rules.js` (see its `_comment`). To read what is live: `gh api repos/Adam-S-Daniel/adamdaniel.ai/rules/branches/main`.

- **Every CI job that runs on pull requests is a required check** unless this repo documents why not. To add one, ship the caller and the `repo-settings.yml` change together.
- A required check must always report; see the path-filtering rule above.
- `prod-mutate`, `host-loop` and `deploy-preview` are not required: the first two run post-merge and `deploy-preview` is path-filtered. `platform-pin-consistency` is not required either.
- `cms-feature-branches` (`.github/rulesets/cms-feature-branches.json`) requires `editorial / validate-content` on PRs into `cms/**`, `claude/**`, `feat/**`, `fix/**`, `chore/**`, `test/**`, `ci/**` and `docs/**`; without it GitHub's `mergeable_state` goes `unstable` as soon as the auto-merge job's own pending state is queued (issue #79).
- A stuck or cancelled required check is diagnosed by the **red-ci-adamdaniel-ai** skill and cms-platform's [`docs/STUCK-PR-TRIAGE.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/STUCK-PR-TRIAGE.md).

### Admin review dashboard

`/admin/reviews/` is gem-delivered (cms-platform's `theme/admin/reviews/`, see [`docs/ADMIN-DELIVERY.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/ADMIN-DELIVERY.md)). It lists the pending visual-regression reviews, plays `preview-pr{N}.adamdaniel.ai/regression.mp4`, shows the stats from `regression.json` and offers one-click approve or request-changes.

## Architecture Decision Records

Non-obvious decisions — the kind that invite "let's just change it back" without context — live as Nygard-style ADRs under [`decisions/`](decisions/). The README there has the format, the index and the when-to-write-one rules. New ADRs are numbered `NNNN-kebab-title.md` starting at `0001`, and the README's index gets a new row in the same commit. If you find yourself writing a long PR description explaining *why* a one-line config change isn't crazy, write an ADR instead and link it from the PR.

## Branch hygiene before opening a PR

Before staging changes or opening a PR, run `git log origin/main..HEAD --oneline` and confirm it lists only this task's commits. If it lists anything else, cut a clean branch off `origin/main` (`git checkout -b <new-branch> origin/main`) and redo the work there. This matters most in reusable worktrees (`.claude/worktrees/<name>/`), where stale commits accumulate, sometimes one that *deletes* files the task edits. This repo squash-merges (it is one of the three cms-platform-managed repos, kept on squash for Decap publishing), so after a merge `git diff main...branch` still shows the squashed commits; use the two-dot `git diff main..branch --stat` to see what is genuinely still pending.

## Bootstrap infrastructure, the OAuth proxy and `CMS_E2E_PAT`

These are platform-owned and described once, in `AGENTS.md`: the bootstrap wrapper and its pinned exports (`CREATE_APEX_DNS_RECORDS`, `ADMIN_CSP_MODE`, `ADMIN_DOMAIN`, `CREATE_OIDC_PROVIDER`) are in [`AGENTS.md`](../AGENTS.md#aws-resources-us-east-1), and the secrets are in [`AGENTS.md`](../AGENTS.md#github-actions-secrets). `CMS_E2E_PAT`'s scope and why it needs each permission is cms-platform's [`docs/CONSUMER-PROVISIONING.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONSUMER-PROVISIONING.md#cms_e2e_pat--cms-automation--canary-loops).

## Failure comments and the recursion gate

Both are cms-platform composite actions that its reusable workflows call; this repo has no `.github/actions/` directory and no caller passes them anything. The post-failure comment (a marker-tagged, gitleaks-scrubbed PR comment with the failing log) is the **post-failure-comment** skill; the recursion gate that keeps a real-prod loop from re-triggering itself on its own canary-merge push is [`.github/actions/cms-recursion-gate/action.yml`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/.github/actions/cms-recursion-gate/action.yml) with its rationale in cms-platform's `docs/CI-INVARIANTS.md`. A caller's `pull-requests: write` grant is what lets the comment land; keep it when editing a caller's `permissions:`.
