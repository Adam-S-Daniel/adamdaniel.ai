---
name: embeddable-tool-pages
description: Add a self-contained interactive tool to the site's Tools section, or embed one in a blog post. Use when asked to publish a self-contained interactive HTML app (an explorable, calculator or widget) as a Tools page, to embed one in a post, or to add a new top-level site section. Not for embedding third-party media such as a video. Covers the `tools` Jekyll collection, the static-asset + iframe embed pattern, the Decap CMS wiring (admin/collections.site.yml), the `cms.nav_links` nav entry, and embedding the same tool in a post.
---

# Embeddable tool pages

The site has a **Tools** section (`/tools/`) for small, self-contained
interactive things — explorables, calculators, diagrams. Each tool is a
standalone HTML app served as a static asset and shown inside the site chrome
via an `<iframe>`. The same asset can be embedded in a blog post.

This pattern keeps a self-contained app (its own `<head>`, scripts, CDN deps)
isolated from the site's CSS/JS — no collisions — while still giving it a real
page with the header, footer, and a clean `/tools/<slug>/` URL.

## How the Tools section is wired

Five pieces, all already in place; a *new* tool edits none of them. It adds
two files of its own, the static asset and its `_tools/<slug>.md` entry (steps
below).

| Piece | File | Role |
| --- | --- | --- |
| Collection | `_config.yml` → `collections.tools` (`output: true`, `permalink: /tools/:slug/`) + a `defaults` entry mapping `type: tools` → `layout: tool` | makes `_tools/*.md` render at `/tools/<slug>/` |
| Layout | `_layouts/tool.html` (local; extends the gem's `default`) | renders title, description, the embed `<iframe>`, "Open full screen" + "Source" links, and the markdown body |
| Index | `tools/index.html` (`permalink: /tools/`) | the card grid, modeled on `projects/index.html`; featured tools sort first |
| Nav | `_config.yml` → `cms.nav_links` | the gem header renders Blog, then each `label`/`url` entry here; the **Tools** entry is `url: /tools/` (keep the trailing slash: it marks pages under it as current) |
| CMS | `admin/collections.site.yml` | surfaces a **Tools** collection in the Decap admin. Spliced into the generated `admin/config.yml` at the `# __SITE_COLLECTIONS__` marker by the gem's `decap_config_hook.rb` |

The local `_layouts/tool.html` **shadows** the gem-shipped layouts (Jekyll
prefers site files over theme-gem files). That's the sanctioned override seam
(see the `theme:` note in `_config.yml`), but it can drift from the gem — keep
it minimal. The header is the gem's own; a new top-level section gets its nav
link from a `cms.nav_links` entry, not a header override.

## Add a new tool

1. **Drop the self-contained app** at `assets/tools/<slug>/index.html`. It must
   be a complete HTML document and should not assume the site's CSS. A file
   with no YAML front matter is copied through verbatim and served at
   `/assets/tools/<slug>/`. (Keep a copy verbatim from its source repo so it
   stays easy to re-sync; note the source commit in the page/PR.)

2. **Create the collection entry** `_tools/<slug>.md`:

   ```yaml
   ---
   title: My Tool
   slug: my-tool
   description: One-line summary (shown on the index and the page header).
   featured: false
   embed_src: /assets/tools/my-tool/
   source_url: https://github.com/Adam-S-Daniel/my-tool   # optional
   ---
   Markdown context shown below the embed.
   ```

   `embed_src` is what the layout iframes. The CMS requires it
   (`admin/collections.site.yml`), so only a hand-written `_tools/<slug>.md`
   can omit it, for a non-embed page.

3. **Build and verify** (no CSP is enforced on public `/tools/` pages — the
   admin CSP covers `/admin/` only — so inline scripts and CDN deps work):

   ```bash
   bundle exec jekyll build
   # confirm _site/tools/<slug>/index.html exists, the iframe src is
   # /assets/tools/<slug>/, and _site/admin/config.yml parses and lists the
   # tool under collections (the CMS render runs at post_write).
   ```

   The raw `/assets/tools/<slug>/` page stays out of `sitemap.xml` on its
   own: `_config.yml` sets `sitemap: false` for the whole `assets/tools`
   defaults scope, and `scripts/verify-build-artifacts.rb` fails if one is
   listed. Nothing to add per tool.

That's it — the index, nav, and CMS pick it up automatically from the
collection.

## Embed a tool in a blog post

Use the standard HTML-embed seam (see *Embedding HTML / Widgets* in `docs/CMS-ADMIN.md`):
an `<iframe>` to the same asset, inside the sentinel block, and link the
permanent `/tools/<slug>/` page so readers can open it full-screen.

```html
<!-- html-embed:start -->
<div class="post-embed">
<iframe src="/assets/tools/<slug>/" title="My Tool" loading="lazy"
  style="width:100%; height:80vh; min-height:560px; border:1px solid #E4DFD4; border-radius:8px;"></iframe>
<p style="font-size:0.85em"><a href="/tools/<slug>/">Open the full-page version →</a></p>
</div>
<!-- html-embed:end -->
```

The Decap `/preview/` renders the embed but does **not** run iframe content
(scripts inserted via `innerHTML` don't execute); confirm the live behavior on
the PR preview environment, where the page loads as a real document.

## Notes

- New `_tools/*.md` entries render at build; no Decap UI delete spec exists for
  the collection, so the `create:`/`delete:` flags in `admin/collections.site.yml`
  are informational (both are `true` in `admin/collections.site.yml`).
- A tool with a `_data/tool_sources/<slug>.yml` record (today `claude-memory-map`
  and `skills-evals`) is **automation-managed**: the source repo's workflows
  sync `assets/tools/<slug>/` (PR w/ auto-merge) and mirror source-repo PRs
  into `tool-preview/*` draft PRs for previews. Don't hand-edit that asset or
  its `_data/tool_sources/` record here — see "Vendored-tool sync + previews"
  in `docs/CMS-ADMIN.md`. A tool synced this way needs the same two workflows in *its*
  repo (copy `site-{sync,preview}.yml` + `scripts/sync-to-site.sh` from
  claude-memory-map and change the slug/paths).
- A `tool-sync/*` PR for an existing tool auto-passes `visual-regression`'s
  `approve-regression` gate with no human reviewer; a brand-new tool's PR gets
  the full run. A sync PR that unexpectedly asks for human review means
  something outside the tool's own asset changed. Mechanics: "Visual-regression
  gotchas" in `docs/WORKFLOWS.md`.
- This skill lives at `.claude/skills/embeddable-tool-pages/`. It is site
  content, so no registry ships it: it is repo-owned, and the
  `skills-bootstrap` SessionStart hook leaves it alone. (The platform's skills
  ship separately as the `cms-platform` bundle; see `docs/SKILLS.md`.)
