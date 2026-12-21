# Testing

What is tested in this repo, what is tested for it by cms-platform, and the site-specific rules for writing and running tests. This repo tracks no `e2e/` tree and no Node toolchain: the Playwright harness, every spec, the selector and the runner configs live in cms-platform and run from a checkout of it. Read this if you are adding a feature, debugging a flaky run, or deciding where a new test belongs.

## 1. Where tests live

| What | Owned by | Where to read |
| --- | --- | --- |
| The Playwright suite (public-page and admin lanes, the browser/viewport matrix, project tags, the custom `base.js` fixture, the real-network publish loops) | cms-platform | [`docs/CONTRIBUTING.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONTRIBUTING.md), [`docs/CONSUMER-COMPATIBILITY.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CONSUMER-COMPATIBILITY.md) (before writing a spec that runs against a consumer), [`docs/E2E-PARALLELISM.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/E2E-PARALLELISM.md), and the **browser-testing** skill |
| Which workflow runs what on a pull request, and which paths skip it | this repo's callers | [`WORKFLOWS.md`](WORKFLOWS.md#salient-paths-per-workflow) |
| Jekyll plugin unit tests (`theme/spec/`) and the OAuth-proxy Lambda tests | cms-platform | its own CI, not run here |
| The built-site verifier, its regression matrix, two widget checks, and the bootstrap-wrapper and line-ending tests | this repo | section 2 below |

A spec for a behavior this site shares with every platform site belongs in cms-platform, not here. A rule that is only true of this site's content (a collection's fields, a published page, a tool embed) belongs in the verifier below.

To run the harness against this site, check cms-platform out at `platform.lock`'s `platform_ref` into `.cms-platform/`, `npm ci` in `.cms-platform/e2e`, export `SITE_ROOT` to this repo and run Playwright from there; the commands are in `AGENTS.md`, "Key commands". `scripts/setup-test-environment.sh` installs the apt packages and gems and, once `.cms-platform/` exists, the harness install and browsers; it calls `sudo`, so run it in your own terminal.

## 2. Tests this repo owns

**The post-build verifier.** `scripts/verify-build-artifacts.rb` is the
site-owned half of the platform's `site-verify` seam: the reusable runs it
when it exists and no-ops when it does not, so before issue #3970 the required
check passed without building anything. It asserts properties of the built
`_site/` (every published page and post builds and every `published: false`
one does not; canonical and Open Graph tags; internal links resolve; no
unresolved Liquid; feed, tag feeds and sitemap parse and exclude test
fixtures; tool pages embed a vendored app that exists; the rendered Decap
config parses and points at this repo). Which pages and posts exist, and at
which URL, is read from Jekyll itself (the verifier loads the site's bundle
and lets Jekyll read the source tree in-process), never predicted or
hardcoded; no assertion compares rendered text with source text. An
assertion may fail only on a genuinely broken build, never on a legitimate
authoring choice. The default verifier entrypoint also runs the regression
matrix, unless `SITE_VERIFY_SELF_TESTS_HANDLED=true` says the workflow has
dealt with it (CI sets that; see below); matrix children pass
`--artifacts-only` to avoid recursion. Run it locally
with `bundle exec jekyll build && bundle exec ruby scripts/verify-build-artifacts.rb`.
Before spawning the matrix, the verifier clears `JEKYLL_NO_BUNDLER_REQUIRE` from
the child environment: Jekyll's plugin manager sets that variable in its current
process, while the matrix needs its fresh Bundler process to load site plugins.

**The verifier's regression matrix.** `scripts/test-verify-build-artifacts.rb`
applies each ordinary content edit (no tags, future-dated, `published: false`,
non-ASCII slug and tag, custom permalinks, inline `{% raw %}` Liquid, a
fenced `${{ }}` first block, `sitemap: false`, noindex, new tools with and
without `featured:`, the last post unpublished or deleted, ...) to a scratch
copy, builds it, and requires the verifier to stay green; it also applies
real defects (missing sitemap, broken link, unresolved Liquid from a layout,
corrupt feed XML, ...) and requires a plain-English FAIL with no Ruby
backtrace. The required `site-verify / site-verify` check runs this matrix
once, in the platform reusable's own self-test step, and sets
`SITE_VERIFY_SELF_TESTS_HANDLED=true` on the verifier step so the default
entrypoint does not run it a second time. A pull request that changes CMS
content only skips the matrix (a post cannot change the verifier) and still
runs the verifier. Each matrix child uses `--artifacts-only`. Run a focused subset locally with
`bundle exec ruby scripts/test-verify-build-artifacts.rb [name-substring]` (no
network; cases run one per CPU in parallel, `VERIFY_MATRIX_JOBS=1` runs them one
at a time). The header of the verifier lists the theme-gem couplings a platform
bump can trip.

The tool layout also swaps the iframe for an "Open <title>" link under 700px (one
scroller on a phone) and sizes the desktop frame to `100vh` minus the 3.5rem header; the
verifier's `TOOL PHONE` and `TOOL FRAME` checks guard both (cases tagged `UX 21`).
Both Open links carry the page's address fragment, read when a link is about to be
used, because a framed tool can keep its state there (the Claude Memory Map mirrors it
with `history.replaceState`, which fires no `hashchange`); without it a link shared from
a desktop opens the default state on a phone (#5921). The verifier's `TOOL LINK HASH`
check looks for the script's tokens; [scripts/check-tool-open-links.js](../scripts/check-tool-open-links.js)
is the real-browser check (phone tap, desktop click and keyboard after an in-frame
change). It is not a CI lane; serve a built `_site` and run
`PLAYWRIGHT_MODULE=<harness>/e2e/node_modules/playwright node scripts/check-tool-open-links.js http://127.0.0.1:<port>`.

The tool embed-stage declaration guard runs in the required
[`site-verify / site-verify` job](../.github/workflows/site-verify.yml), which
runs the full regression matrix on every pull request that is not content-only. Its cases
(`bundle exec ruby scripts/test-verify-build-artifacts.rb '#4117'`)
cover missing or narrow widths, invalid pixel tokens, centering declarations,
matching iframe width, whitespace/final-declaration handling, and an author-selected
custom layout. Nokogiri's HTML5 DOM requires every matching iframe to be a direct child
of its guarded `div.tool-embed`; a detached iframe or a wrong-src decoy stage fails.
Intervening wrappers fail even without inline styles: arbitrary wrapper CSS cannot be
established statically, and a wrapper constrained by width, max-width, or a stylesheet
class can narrow the iframe despite a wide ancestor stage. The regression cases cover
each constraint and multiple wrapper levels. Fake iframe tags in comments and script text
do not count. Both the stage and matching iframe must have absent inline `max-width`
and `max-inline-size` declarations or effective values of `none`: any other value is
rejected because this static contract cannot establish whether CSS math or other
constraints preserve the desktop width. Diagnostics show the effective caps. Regression
cases cover narrow caps, explicit `none`, and their priority conflicts on both elements.
For this site's horizontal writing mode, inline `width` and `inline-size` compete for
the same effective width on both elements. The guard normalizes the logical alias
before resolving priority and declaration order, so an appended narrow `inline-size`
cannot hide behind a correct physical `width`. The `embed logical width` matrix cases
cover equivalent aliases, narrow overrides, duplicate logical declarations, mixed-case
spaced priority suffixes, and physical/logical conflicts in both orders.
Parser exceptions become assertion failures. Priority cases require
`!important` to beat later normal
declarations and the last declaration to win among equal priorities; unsupported
comments and other syntax outside the lexical contract fail the guard. This is a
known horizontal site-layout contract, not a general CSS evaluator for arbitrary
writing modes or stylesheets; browser checks establish
the desktop layout behavior.

**The GHA-bench widget's checks (#4114, #4084).** The post at
`/blog/introducing-gha-bench/` carries an inline widget (sliders plus a ranked
table) that no platform spec covers. Two scripts guard it. [scripts/check-bws-widget.js](../scripts/check-bws-widget.js)
runs inside the verifier (the "GHA-bench widget" section): it replays Home/End
and odd values against the built post's inline script in a fake DOM that snaps
range values to their `step` like a browser, and requires the four weights to
total exactly 100. It also checks every Model label on initial desktop and phone
loads, viewport changes, and phone slider rerenders: phone labels preserve the
model, context, and effort tokens with compact separators. The required
[site-verify / site-verify](../.github/workflows/site-verify.yml) lane runs these checks and a regression matrix case
that restores the original full Model cells and must fail.
[scripts/check-gha-bench-phone.js](../scripts/check-gha-bench-phone.js) is a real-browser check of
the phone layout (no page scroll, one-line rows, swipe hint, edge fade, a visible keyboard focus ring, pinned
Model column, Code reachable), compact labels through slider moves and viewport
changes, and the same 100% total; it is not a CI lane
(no Node toolchain here), so run it after touching the widget: serve a built
`_site` on your own port, then
`PLAYWRIGHT_MODULE=<harness>/e2e/node_modules/playwright node scripts/check-gha-bench-phone.js http://127.0.0.1:<port>`
(`BROWSER_ENGINE=webkit` for WebKit).

**The bootstrap wrapper's test.** `scripts/test-bootstrap-deploy-wrapper.sh` runs
`infrastructure/bootstrap/deploy.sh` from a scratch copy with stub `aws`/`git` and a stub
platform `deploy.sh`, and asserts the env it receives: `ADMIN_CSP_MODE` defaults to `enforce`
(and `report-only` still overrides it), `CREATE_APEX_DNS_RECORDS=true`, `ADMIN_DOMAIN` defaults to
`admin.<apex>` (an explicit value passes through and an empty one rolls back), and
`CREATE_OIDC_PROVIDER` stays `false` even when the caller sets `true`. No CI lane runs it, so
run it whenever the wrapper changes: `bash scripts/test-bootstrap-deploy-wrapper.sh` (no network,
no AWS call).

**The line-ending test.** `scripts/test-gitattributes-eol.sh` checks, in a throwaway `git init`
repo with `core.autocrlf=true`, that `.gitattributes` keeps text files LF in the working tree
(issue #4085: CRLF broke Jekyll excerpts and bash scripts on Windows) and binaries untouched, with
a negative control. No CI lane runs it; run it whenever `.gitattributes` changes:
`bash scripts/test-gitattributes-eol.sh` (no network).

**The hero link rail's test.** `scripts/test-hero-links-include.rb` asserts the markup of `_includes/hero-links.html` (the homepage hero's link rail) with plain assertions, no build and no network. No workflow here runs it; run it when you change the include: `ruby scripts/test-hero-links-include.rb`.

**The Liquid output lint.** `scripts/liquid-escape-lint.sh` is the pre-commit guard that runs `scripts/liquid-escape-lint.rb` over the staged `.html` and `.xml` templates, so every Liquid `{{ ... }}` ends in a filter that encodes for where it prints. CI's copy of this check is cms-platform's ([`docs/CI-INVARIANTS.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/CI-INVARIANTS.md), "Liquid output is encoded where it prints"); bypass one local commit with `SKIP_LIQUID_ESCAPE_LINT=1`.

## 3. Network allowlists for the harness

Playwright fetches its browser binaries from a few CDNs the first time `npx playwright install` runs, so a sandboxed shell or cloud environment needs outbound access to `cdn.playwright.dev`, `playwright.download.prss.microsoft.com` and `playwright.azureedge.net`. CI hits the same CDNs, and apt, on every project job, because each job installs its own browser engine inline; the bounded, retried install and the measurements behind it are in cms-platform's [`docs/E2E-PARALLELISM.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/E2E-PARALLELISM.md).

### Claude cloud environment egress list ("My Whitelist")

The network setting of the Claude cloud environment these sessions run in. A host not on it answers `Forbidden (agent proxy: no rule or network setting allows this host)`. Only the owner can edit it; this is the copy as of 2026-11-25 (saved again that evening), so update it here in the same change that edits the environment.

- Claude: `claude.ai`, `claude.com`, `*.claude.ai`, `*.claude.com`, `*.frame.claudeusercontent.com`, `*.frame.staging.claudeusercontent.com`
- GitHub: `github.com`, `*.github.com`, `githubassets.com`, `*.githubassets.com`, `githubstatus.com`, `*.githubstatus.com`
- Actions artifact downloads: `*.blob.core.windows.net`
- Our sites: `adamdaniel.ai`, `*.adamdaniel.ai`, `jodidaniel.com`, `*.jodidaniel.com`
- Decap: `decapcms.org`, `*.decapcms.org`
- Playwright browser downloads: `playwright.dev`, `*.playwright.dev`, `playwright.azureedge.net`, `*.playwright.azureedge.net`, `*.download.prss.microsoft.com`
- Docs: `docs.microsoft.com`, `*.docs.microsoft.com`, `learn.microsoft.com`, `*.learn.microsoft.com`, `developers.openai.com`, `*.developers.openai.com`, `learn.chatgpt.com`, `agents.md`, `*.agents.md`, `agentskills.io`, `*.agentskills.io`
- Other: `unpkg.com`, `substack.com`, `adam-usage-sink-2026-11.s3.us-east-1.amazonaws.com`

**Why the wildcard:** the Actions artifact host is one of a numbered pool (`productionresultssa5` was refused on 2026-11-12, `productionresultssa16` on 2026-11-25), so a single numbered host would be refused again when the pool rotates. Without access a cloud session cannot read a failed e2e run's artifacts.

## Test-Driven Design and the UI-test boundary (moved from AGENTS.md)

Moved verbatim from AGENTS.md's `## Test-Driven Design` section, which now keeps
only the red-green rule, the one-line "never bypass the UI" imperative, and the
harness-hygiene carve-out in summary form. The full argument — which specs are
covered, what counts as a back door, and why the setup/cleanup carve-out does not
weaken the rule — lives here.

- **Never bypass the UI in a UI test.** If a spec exists to validate that an editor's click does what we expect — driving Decap admin, the deploy-status pill, the publish-via-auto-merge shim from the editor's POV — the test MUST go through the actual UI. Calling the underlying API programmatically (e.g. `page.evaluate(fetch(...))` against the GitHub API, hitting the shim's `__callMerge` directly, peeking at workflow runs / PR state instead of waiting for the user-visible signal) defeats the test's purpose and lets a broken UI silently regress. If the UI is broken, the test surfacing that breakage IS the point — fix the UI, don't paper over it. The publish-via-auto-merge-browser.spec.js route-mocked unit test exists for the shim's internal contract; the real-network specs (`cms-publish-loop*`, `cms-delete-published`) cover the Decap-UI-driven chain end-to-end and must keep doing so.
- **No back doors in the spec body — with an explicit harness-hygiene carve-out for setup/cleanup.** "Never bypass the UI" governs the *behaviour under test*: the spec's own forward (and, where applicable, backward) leg MUST drive the real Decap UI through Save → Status:Ready / `cms/ready` → auto-merge → deploy, never a programmatic API substitute. **Setup and post-test cleanup, however, MAY use the GitHub API for fixture LIFECYCLE** — reading a fixture's state from `main`, seeding/removing a fixture through a labelled fixture PR (`cms-fixture-pr.js`'s `seedFixtureViaPr`/`removeFixtureViaPr`), or an existence-only delete in `afterAll`. That is *harness hygiene* (resetting/reaping test state between runs), not the behaviour the spec validates, so it does not "skip the chain the test exists to validate" — the chain is still exercised by the spec body's UI-driven legs. The important invariant is that the **primary** leg stays UI-driven; only the safety-net is API. Per #1771 step 4 the prod-loop `afterAll` is now an existence-only **delete** (remove the uniquely-named ephemeral post if it is still on `main`) rather than a content-restore — there is no shared baseline to restore, so there is nothing for an API write to corrupt. (Where a spec *also* drives a backward leg through the UI — e.g. the toggle-only `cms-unpublish-republish` specs — that is still good practice for the extra coverage; it is no longer a hard requirement of this rule.) The route-mocked `publish-via-auto-merge-browser.spec.js` is still allowed to use the shim's programmatic `__callMerge` because that spec's entire reason for existing is the shim's internal contract, not the editor's experience.

## Sandboxed-shell gotchas for the admin e2e lane

Two gotchas bite when running the admin (`@admin-read` / `@admin-write`) lane in a sandboxed or Claude-Code-web session; CI hits neither (it has a working Jekyll and installs browsers per job). (A third, Decap failing to mount because its bundle came from unpkg.com through an untrusted egress CA, is gone: since cms-platform#1197 the admin loads Decap 3.17.3 from the gem, same-origin, so it needs no `ignoreHTTPSErrors` workaround.)

1. **`bundle exec jekyll` → "command not found: jekyll" (rbenv shim not rehashed).** Don't fight it: build once with the full-path binary (`"$(rbenv which jekyll 2>/dev/null || echo /opt/rbenv/versions/*/bin/jekyll)" build`) and start the two servers **manually** — `.cms-platform/e2e/node_modules/.bin/serve _site -l 4000 --no-clipboard` + `.cms-platform/e2e/node_modules/.bin/decap-server` (both are harness devDependencies; the repo root has no `node_modules`). Playwright's `webServer.reuseExistingServer` (true off-CI) then sees ports 4000/8081 already up and skips its own failing `bundle exec jekyll build` command.
2. **WebKit launch fails with missing `.so`s** (`libflite…`, `libwebpdemux…`). Once, from `.cms-platform/e2e`: `npx playwright install-deps webkit` (needs apt/root).

## Code quality: lint toolchain, line width, pre-commit hook (moved from AGENTS.md)

Moved verbatim from AGENTS.md's `## Code quality` section, which keeps each rule
in one-line form plus the "parse structured formats with a real parser" rule
(deliberately still inline there, because it governs any script written in this
repo, not just the lint toolchain).

**There is no lint toolchain in this repo, by decision (2026-09-14).** The root `package.json` — eslint, prettier, stylelint, markdownlint-cli2, and a second `@playwright/test` beside the harness's — its lockfile, and the matching config files were removed. Nothing in CI ever installed them: every reusable's `npm ci` runs in the platform's `.cms-platform/e2e` against *its* lockfile, so the root lockfile was exercised by nothing, Dependabot security jobs against it could not resolve (the last, `smol-toml` pinned by `markdownlint-cli2`, is run 34793815589), and `npx playwright` at the repo root resolved a different `@playwright/test` than the harness config it was handed. The heavyweight lint toolchain stays **platform-internal**; this thin consumer has almost nothing left for it to lint (no `e2e/`, `admin/*.css`, `assets/css/`, `*.py`, `*.rb`, `pyproject.toml`, or `tests/`). If a lint is ever wanted here again, the platform's **code-quality** skill is the reference, and a manifest should carry only that tool — never a copy of what the harness already installs.

**Line width — 100 columns, house-wide.** The formatters that reflow code (all platform-side now; `.editorconfig` here carries only the hint) target 100: Prettier (`printWidth: 100`, on top of the otherwise-standard config), Ruff (`line-length = 100`), and RuboCop (`Layout/LineLength: Max: 100`). `.editorconfig` carries `max_line_length = 100` as the editor hint. The 80-column default wrapped Playwright method chains onto 3-4 lines each and inflated the JS line count far past what the dedup pass removed; 100 keeps statements on one line without sprawling. **Markdown and YAML opt out** (`max_line_length = off`; yamllint `line-length: disable`; markdownlint `MD013: false`) — prose, long URLs/tables, and workflow `${{ }}` expressions run longer by nature, and rewrapping them is pure churn. CSS has no line-length rule. When adding a new code language, set its formatter's width to 100 too.

**Local — pre-commit hook.** `scripts/lint-staged.sh` (platform-delivered by `dev-hooks-sync.yml`, wired into `.githooks/pre-commit` and `.gitconfig-fragment`) lints only the **staged** files of each language, and **skips any linter whose tool is absent** — which, with no root `node_modules`, is every npm-based one here, so the hook is effectively inert on this repo and never blocks a commit. Bypass one commit with `SKIP_LINT_STAGED=1`.
