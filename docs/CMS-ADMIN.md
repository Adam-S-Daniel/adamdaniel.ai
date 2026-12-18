# CMS admin: content model & live preview

Reference for the Decap CMS content model (collections, fields, the automated-test-fixture convention) and the live-preview machinery (the `/preview/` page, the admin dashboard affordances, mobile responsiveness, and the HTML-embed widget seam). Read this when adding/changing a collection field, touching anything under the (gem-delivered) `admin/` UI behavior, or debugging why a preview/post link/mobile layout doesn't work as expected.

## `admin/` is gem-delivered — do not re-vendor (moved from AGENTS.md)

Moved verbatim from AGENTS.md's `## Architecture` section, which keeps the
one-line ownership rule and a pointer here.

**`admin/` is GEM-DELIVERED (do not re-vendor the machinery).** As of cms-platform v0.1.4 the Decap admin UI + its `config*.base.yml` templates ship inside the `cms-platform-theme` gem (pinned in `Gemfile` / `platform.lock`); the gem's Decap render hook copies that machinery into `_site/admin/` and renders `_site/admin/config.yml` at build time. This repo therefore tracks **only the site-owned seam** `admin/collections.site.yml` (plus its template `admin/collections.site.yml.example`), which supplies the per-site collection list the render hook splices into the platform's base collections; the `admin/*.js` / `admin/*.base.yml` / `admin/index*.html` machinery is **no longer vendored here** (the full e2e harness moved to the platform too — `e2e/` is no longer tracked in this repo). To change the admin UI, edit it in **cms-platform** and ship a release; the sync path is a gem bump (`Gemfile` tag + `platform.lock`) landed by **`platform-bump.yml`** — Dependabot's `bundler` ecosystem `ignore`s this gem (cms-platform#242). Do NOT copy admin machinery back into this repo — a re-vendored copy would shadow the gem and silently drift. Anything below that references in-repo `admin/config*.yml` or `e2e/cms-*.spec.js` describes the platform-owned source of truth, not files you edit here.

## Content model

| Collection | Folder | Type | Key fields |
| --- | --- | --- | --- |
| Posts | `_posts/` | folder | title, date, tags, excerpt, featured_image, published, publish_date, test_fixture (hidden) |
| Tags | `_tags/` | folder | name, description. The `_tags/` directory currently exists but is empty (only `.gitkeep` — no curated tag files checked in today); the Decap collection is still configured. |
| Projects | `_projects/` | folder, **hidden in the admin while Projects is off**: `cms.base_collections` in `_config.yml` omits `projects` because `collections.projects.output: false` means entries render nowhere; add `projects` back to that list when you enable Projects (#4082). Fields: title, technology, url_link, featured, images (gallery). The `_projects/` directory currently does not exist on disk at all in this repo checkout; the Decap collection still defines `_projects/` as a folder collection, so creating an entry (or the directory) works — only the on-disk directory is currently absent. |
| Tools | `_tools/` | folder | title, slug, description, featured, embed_src, source_url, body — self-contained interactive tools shown at `/tools/` and `/tools/<slug>/`. Site-owned collection (declared in `_config.yml` + `admin/collections.site.yml`, not the platform base). See **Tools section** below. |
| Pages | `pages/` | folder | title, body, permalink, published (was `files:` until PR #33) |
| E2E Canaries | `_e2e/` | folder | system collection used by `e2e/cms-publish-loop*.spec.js` and `e2e/cms-delete-published.spec.js`; URLs at `/e2e/canary-{post,page,project}/`. Excluded from feeds, sitemap, and listings; rendered with `noindex,nofollow`. The publish-loop tests drive admin actions against these stable, unadvertised entries and assert the result on the public site. Between runs the body is reset to a baseline so the URLs always show innocuous content. `create: true, delete: true`: both flags exist so the UI-driven delete spec can drive the full CRUD lifecycle without back doors — `create: true` lets the test seed its throw-away `canary-delete-<runId>.md` fixture via the editor's "+ New E2E Canary" button instead of `seedFixtureViaPr`; `delete: true` is what makes the "Delete published entry" menuitem render. The `[E2E TEST FIXTURES — DO NOT EDIT]` collection label is the convention-only guardrail against accidental editor-driven mutation. |

Every folder collection in `admin/config*.yml` ships with **explicit** `create: true` AND `delete: true`. Decap defaults both to true, but spelling them out keeps editor capabilities visible in the YAML and survives any future major-version default change. The `cms-config.spec.js` invariants enforce this for posts/tags/projects/pages. **Caveat for tests that drive UI delete:** Decap respects `delete: false` and renders the status menu without a delete option — a UI-driven delete spec on a `delete: false` collection cannot work (run #25491225206 hit exactly this on the e2e collection: 30 s click timeout because the "Delete published entry" menuitem never rendered). If you add a UI-delete spec to any collection, audit that collection's `delete:` flag.

The earlier Sveltia CMS bundle silently ignored `publish_mode: editorial_workflow` (the upstream feature is unimplemented as of 0.158), so every Save tried to commit straight to `main` and got rejected by GitHub's branch ruleset with "Repository rule violations found / Changes must be made through a pull request." Switching back to Decap fixed both Save and Delete because Decap implements the editorial workflow: each Save lands on a `cms/...` branch and opens a PR. See PR history for the swap commit.

`reading_time` is computed at build time (word count ÷ 200 + 1) — there is no editor-facing field.

**Automated-test fixtures (`test_fixture`).** The posts collection carries a hidden `test_fixture` boolean (`widget: hidden`, `default: false`) in all three `admin/config*.yml`. The E2E canary `_posts` set `test_fixture: true`; real posts never do. As of #1771 step 4 the only *persistent* such `_posts` fixture is the toggle-only `*-e2e-unpublish-canary.md`; the prod-mutate + media loops now create **ephemeral** per-run posts (`2099-12-31-e2e-prod-mutate-<runId>.md` / `2099-12-31-e2e-media-roundtrip-<runId>.md`) deleted within the run. **Caveat (#1771 follow-up):** the ephemeral posts' canonical `composePost` text *does* set `test_fixture: true` (`e2e/prod-mutate-fixture.js`, locked by `prod-mutate-fixture.test.js`), but that text is only the afterAll fallback — the PRIMARY create leg is genuinely UI-driven, and Decap writes only the posts-collection fields. Since `test_fixture` is a hidden `default: false` widget the editor can't toggle (and the collection has no `sitemap`/`robots` field at all), the post that actually lands on `main` from the "+ New Post" UI carries `test_fixture: false` and no `sitemap`/`robots` keys (verified against the real `Create Post` commits). So consumers that must recognise these UI-created canaries — the Posts-list hide, and the public-content `@parity` crawl exclusion — key on the **structural `e2e-` slug signature** (`/^\d{4}-\d{2}-\d{2}-e2e-/i` in `admin/posts-list-enhance.js`; `e2e/public-content.js`'s `isTestFixturePost`), not solely on the flag. The flag still drives the `Automated tests` `view_filters` entry (Decap "Filter by") for the committed fixtures. Decap has no declarative default-on/off for `view_filters` (checked through 3.15.1 in the platform's `posts-list-enhance.js`), so `admin/posts-list-enhance.js` hides fixture rows from the Posts list **by default** (issue #1042: "default to not checked, pre-existing options checked") and exposes a "Show automated-test posts" toggle. The hide is **non-destructive** — fixture `<li>`s are reordered to the end of the list, not removed — so specs that click `a[href*="…/entries/"]`.first() (`cms-smoke`, `manual-walkthrough-contributor`) still land on a visible real post. Specs that drive a canary navigate to it **by direct URL** (`#/collections/posts/entries/<fileSlug>`), the deterministic pattern `cms-unpublish-republish.spec.js` already documents; `cms-publish-loop-prod-mutate{,-preview}` and `cms-media-roundtrip` were migrated off the list-click for this reason. The field is permissive to `validate-content` (it only greps `^title:`/`^date:`) and inert to Jekyll.

**Posts-list summary / "INVALID DATE".** The posts `summary:` renders the date as `{{year}}-{{month}}-{{day}}` (parsed-date tokens), **not** `{{date | date('MMM D, YYYY')}}`. Decap's `date(...)` summary filter runs bundled dayjs on the raw stored string (`YYYY-MM-DD HH:mm:ss ZZ`); that space+offset form isn't ISO-8601, so dayjs falls back to native `new Date()` — Invalid on WebKit/Safari/iOS, so every post rendered "INVALID DATE" there (issue #1042). The parsed-date tokens use the same machinery as the `slug:` template (proven cross-engine; locked by `cms-permalink-contract.spec.js`). The summary line is byte-identical across all three configs — `cms-post-list-summary.spec.js` asserts it verbatim, so any edit must update `EXPECTED_SUMMARY` there too.

### Atom feeds

Per-tag Atom feeds at `/tags/<slug>/feed.xml` are generated by the gem-delivered `tag_feeds` Jekyll plugin (from cms-platform), mirroring `jekyll-feed`'s shape so the same readers parse both. The plugin is order-independent: it collects tags directly from posts rather than reading `site.config["all_tags"]` left by `auto_tag_pages.rb`, so it works whether `auto_tag_pages` runs before or after it. The feed XML body lives in the gem-delivered `_layouts/atom_feed.xml` (cms-platform theme, not vendored in this repo). The RSS icon is rendered by `_includes/feed-link.html`, mounted on `_layouts/default.html` (site-wide feed) and `_layouts/tag.html` (per-tag feed). The site-wide feed at `/feed.xml` continues to come from `jekyll-feed`.

Editor-facing walkthrough: [`CONTENT_GUIDE.md`](CONTENT_GUIDE.md).

### Tools section

`/tools/` hosts small, self-contained interactive things (explorables,
calculators, diagrams). Each tool is a complete standalone HTML app served as a
**static asset** under `assets/tools/<slug>/` and shown inside the site chrome
via an `<iframe>` — so the app's own `<head>`/scripts/CDN deps never collide
with the site's CSS/JS, and it still gets a real `/tools/<slug>/` page.

Wiring (site-owned, not platform base):

- **Collection** — `_config.yml` `collections.tools` (`output: true`,
  `permalink: /tools/:slug/`) + a `defaults` entry mapping `type: tools` →
  `layout: tool`. Entries live in `_tools/<slug>.md`.
- **Layout** — `_layouts/tool.html` (local; `layout: default`). Renders the
  title/description, the embed `<iframe>` (`page.embed_src`), "Open full
  screen" + "Source" links (`page.source_url`), and the markdown body.
- **Index** — `tools/index.html` (`/tools/`), modeled on `projects/index.html`;
  `featured: true` entries sort first.
- **Nav** — the gem's header renders Blog, then each entry of `cms.nav_links`
  in `_config.yml` (Tools, About). The site has no `_includes/header.html`
  override since v0.1.197; add a section to the nav by adding an entry there,
  with a trailing slash on its `url` so pages under it are marked current.
- **CMS** — `admin/collections.site.yml` adds the **Tools** collection to Decap
  (`embed_src` is `required: true`: a Tool without an embed is an empty page, #4116);
  the gem's `decap_config_hook.rb` splices it into the generated
  `admin/config.yml` at the `# __SITE_COLLECTIONS__` marker at `post_write`.

To add a tool: drop the app at `assets/tools/<slug>/index.html` (verbatim, no
front matter → copied through) and add `_tools/<slug>.md` with `embed_src:
/assets/tools/<slug>/`. The index, nav, and CMS pick it up from the collection.
Embed the same asset in a post via the *Embedding HTML / Widgets* seam below.
Today's tools are `claude-memory-map` (vendored from
`github.com/Adam-S-Daniel/claude-memory-map`, entry `_tools/claude-memory-map.md`) and
`skills-evals` (vendored from `github.com/Adam-S-Daniel/skills-evals`, entry
`_tools/evals.md`). Full guide: the **embeddable-tool-pages** skill.

**Embed stage width.** [`_layouts/tool.html`](../_layouts/tool.html) lets the iframe
break out of the 780px column on desktop (up to 1400px, centered on the viewport).
At a 1440px viewport this gives the vendored app its desktop layout, readable
diagram text, and the brief/full labels toggle. Narrow viewports still use the
app's phone layout; phone readability and the full-screen default remain upstream
work in [claude-memory-map](https://github.com/Adam-S-Daniel/claude-memory-map)
([issue #4117](https://github.com/Adam-S-Daniel/adamdaniel.ai/issues/4117)).
[`scripts/verify-build-artifacts.rb`](../scripts/verify-build-artifacts.rb) guards
the known rendered declaration contract for the site-owned `tool` layout: stage
`width: min(1400px, 100vw - 3rem)`, `position: relative`, `left: 50%`,
`transform: translateX(-50%)`, and matching iframe
`width: 100%` as a direct child of its `div.tool-embed` stage. Intervening wrappers
can narrow the iframe and are rejected. On both elements, inline `max-width` and
`max-inline-size` must be absent or effectively `none`; other values are rejected
because the static contract cannot establish their effect on the desktop width.
For the site's horizontal writing mode, inline `inline-size` is equivalent to `width`
on both elements; the two declarations compete by priority and source order rather
than being checked separately. A narrow logical width therefore fails the same guard.
It normalizes whitespace, honors `!important` over later normal
declarations, and uses the last declaration among equal priorities. Since this is
a lexical contract rather than a CSS parser, comments, escapes, quotes, and brace
syntax are rejected. This is a horizontal site-layout contract, not a general CSS
evaluator for arbitrary writing modes or stylesheets; browser evidence validates
the layout itself.
Custom tool layouts remain free to choose their own embed stage.

**Vendored-tool sync + previews.** This is the general contract for ANY tool
repo that vendors onto `/tools/` (today's instances: `claude-memory-map` and `skills-evals`).
A synced tool's copy at `assets/tools/<slug>/index.html` is
**automation-managed — don't hand-edit it here**; change the source repo
instead. The source repo pushes to this one (this repo carries no sync
machinery; its normal PR pipeline does the rest):

- **Sync:** a merge to the source repo's `main` force-pushes branch
  `tool-sync/<slug>` (new copy + provenance in
  `_data/tool_sources/<slug>.yml`) and opens/reuses a PR with
  **auto-merge** enabled — it lands when the required checks pass, then
  deploy-production takes it live. Provenance records the exact source commit;
  the workflow reads it back for compare links.
- **Preview:** each source-repo PR touching the built tool mirrors to
  a **draft** PR from branch `tool-preview/<slug>-pr-<n>`, so the
  standard deploy-preview publishes the changed tool at
  `preview-pr<N>.adamdaniel.ai/tools/<slug>/`. **Never merge these
  drafts** — they close automatically when the source PR closes (deploy-preview
  teardown then runs as usual), and a merged source PR arrives via the
  `tool-sync` PR instead.

Both flows authenticate with the `SITE_SYNC_TOKEN` fine-grained PAT stored in
each **source** repo (Contents + Pull requests RW on this repo — a PAT so its
PRs still trigger CI here; one shared token can serve every tool repo since
the grant is entirely site-side). The workflows live in the source repo
(`.github/workflows/site-{sync,preview}.yml` — claude-memory-map's are the
reference implementation to copy for a new tool); source-repo CI must enforce
that the committed artifact equals its deterministic build output, which is
what makes "copy the committed file" ship the verified artifact. `tool-sync/*`
and `tool-preview/*` are not `cms/*` branches, so the CMS PR sweeps ignore
them.

**Visual-regression gate treatment.** A `tool-sync/*` PR is expected to sail
through `approve-regression` without a human reviewer: `assets/tools/**` +
`_data/tool_sources/**` are a deliberate `NON_SALIENT_OVERRIDES` carve-out in
the platform's `e2e/visual-regression-salient.js` (cms-platform#146), so a
sync-only diff never triggers the regression build. If a tool-sync PR ever
DOES trigger a human regression-review prompt, something outside the tool's
own asset changed — investigate before approving. Full mechanics: the
`visual-regression.yml` section of [`WORKFLOWS.md`](WORKFLOWS.md).

## Live preview and the admin dashboard

Site-owned pieces: `preview.md` publishes the `/preview/` page, whose layout (`_layouts/preview.html`) is gem-delivered. It accepts `?collection=posts|pages|projects` to pick the layout shell, renders with the site's real layouts, and renders Markdown with the theme's own copy of marked, never a CDN. Everything else about the editor's preview and dashboard is platform-shipped admin machinery, documented in cms-platform and not repeated here:

- the preview bridge, the live-URL banner and the posts-list dashboard (status columns, published and draft links, the script load order that specs lock): [`docs/PUBLISHING-UX.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/PUBLISHING-UX.md) and [`docs/ADMIN-DELIVERY.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/ADMIN-DELIVERY.md);
- the mobile-responsive admin CSS (`admin-mobile.css`) and the reachability, shared-editor-helper and ARIA-contract rules for admin specs: the same two docs and the platform's **browser-testing** skill. Why the mobile layer is a CSS overlay and not a Decap fork: [ADR 0003](decisions/0003-extend-decap-for-mobile-instead-of-forking.md).

To change any of it, edit it in cms-platform and ship a release; `platform-bump.yml` lands the gem bump here.

### Embedding HTML / Widgets

Authors can drop a block of raw HTML / JS / CSS into any markdown body — useful for interactive widgets, demos, or anything that doesn't fit Markdown's grammar. Markdown and HTML coexist in the same body: kramdown passes block-level HTML through verbatim, and the markdown around the embed continues to render normally.

**Toolbar (preferred).** The Decap markdown toolbar exposes an "HTML Embed" button on every body field (registered globally via `admin/editor-component-html-embed.js`, which calls `CMS.registerEditorComponent`). Clicking it opens a code field for HTML; saving stores the block on disk wrapped in sentinel comments:

```text
<!-- html-embed:start -->
<div class="post-embed">
…author HTML / JS / CSS…
</div>
<!-- html-embed:end -->
```

The sentinels let the editor round-trip the block between rich-text and raw modes without re-escaping.

**Raw-mode fallback.** Switching the body to "raw" mode and pasting the same sentinel block by hand works identically. Bare block-level HTML (no sentinels) also renders — kramdown passes it through — but only the sentinel form re-hydrates as a single editable component when you flip back to rich-text mode.

**Reusable widgets — `/assets/widgets/<name>/`.** For widgets used across multiple posts, drop shared assets into a per-widget folder under `assets/widgets/`:

- `assets/widgets/<name>/widget.css`
- `assets/widgets/<name>/widget.js`

Reference them from inside the embed:

```html
<link rel="stylesheet" href="/assets/widgets/<name>/widget.css">
<div id="<name>-root"></div>
<script src="/assets/widgets/<name>/widget.js" defer></script>
```

Files under `assets/` are copied through by Jekyll without any config change.

**Preview caveat.** `/preview/` renders the embed visually (marked.js → innerHTML), but `<script>` tags inserted via `innerHTML` do **not** execute. A banner appears at the top of the preview whenever an embed is detected. For full-fidelity testing of JS-bearing widgets, use the PR preview environment.

**Markdown inside the embed.** kramdown defaults (`parse_block_html: false`) deliberately don't parse markdown inside the wrapper `<div>`. Author the embed as pure HTML; if you need prose around the widget, place it before/after the embed block.

**Security note.** Public pages, `/preview/` included, send only `Content-Security-Policy: frame-ancestors 'self'`, which does not restrict scripts or styles, so inline `<script>` and `<style>` in an embed work without ceremony. `/admin/` is different: its CSP has been enforced since 2026-10-05 (the `ADMIN_CSP_MODE=enforce` note in [`AGENTS.md`](../AGENTS.md#aws-resources-us-east-1)), and what it allows is owned by the platform's bootstrap template; read cms-platform's [`docs/ADMIN-AUTH-SECURITY.md`](https://github.com/Adam-S-Daniel/cms-platform/blob/main/docs/ADMIN-AUTH-SECURITY.md) before assuming an inline script runs there. If a public-page CSP ever restricts `script-src` or `style-src`, allowlist either the inline payloads (via hashes/nonces) or migrate widgets into `/assets/widgets/` and allowlist that path. The trust model is "authors are committers" — embeds land via the standard editorial-workflow PR review.

End-to-end coverage lives in `e2e/cms-html-embed.spec.js`.
