# Editor's guide to adamdaniel.ai

A walkthrough for someone using the CMS for the first time. You only need
GitHub for the initial sign-in — everything else happens inside the editor.

---

## 1. Sign in

1. Go to <https://admin.adamdaniel.ai/>. (The old `adamdaniel.ai/admin/` address redirects there.)
2. Click **Login with GitHub** and authorize the app.

That's the only time you'll touch GitHub. From here on you work inside the
CMS shell.

## 2. The collections

The left sidebar shows everything you can edit. Each is a folder
collection — you can **create**, **edit**, and **delete** entries in
each from the CMS UI:

| Collection | What it holds | When to use it |
| --- | --- | --- |
| **Posts** | Blog articles in `_posts/` | Anything dated; goes on `/blog/` |
| **Tags** | Tag descriptions in `_tags/` | Optional — only needed if you want a description on a tag's archive page |
| **Pages** | Static pages in `pages/` | About Me, Contact, plus any new pages you create |
| **Tools** | Interactive tools in `_tools/` | Small self-contained apps shown at `/tools/` |

There is no Projects collection in the sidebar: the site's Projects section
is switched off, so a project entry would render nowhere.

## 3. Write a blog post

Click **Posts → New Post** and fill in the fields. The form is
self-documenting — every field has a hint underneath — but here's the
guided tour:

### Required

- **Title** — the headline. Used for the `<h1>`, browser tab, and social
  cards. The first time you save, the URL Slug is filled in from it, so
  editing the title later does not change the post's address.
- **Date** — defaults to "now". Don't change it unless you're backdating
  a post on purpose; the URL contains the date.
- **Body** — the article itself, in Markdown. Toggle between *rich text*
  and *raw* with the toolbar button at the top of the editor. Drag images
  straight in to upload them.

### Optional but recommended

- **URL Slug** — the post's address. Leave it blank and it is filled in from
  the title the first time you save; after that it stays put even if you
  change the title. Only type one yourself if you need a specific URL or
  you're replacing an existing published post (in which case it must match
  the old one to avoid breaking inbound links). Changing it later moves the
  post to a new address, and old links stop working.
- **Excerpt** — one or two sentences shown in listings, RSS, and social
  share cards. Aim for ≤ 160 characters.
- **Tags** — type a tag and press Enter; repeat for additional tags. New
  tags get an archive page automatically — no need to create them up
  front. (See *Tags collection* below if you want to give a tag a
  description.)
- **Featured Image** — uploaded into `assets/images/uploads/`. Used as
  the post hero and the social-share thumbnail.

### Publishing controls

Two fields decide whether and when the post is on the site:

- **Hidden** (switch, first in the form):
  - **Off** (the default) — the post appears on the site once you
    publish.
  - **On** — the post stays in the repository but is left out of the
    build. Use this to take a post down without deleting it.
- **Publish Date** (optional, just below **Date**):
  - Set a future date to schedule the post. **Hidden** turns on by
    itself until then. The `publish-scheduled-posts` workflow runs daily
    at 14:00 UTC (9 or 10 AM Eastern), finds posts whose date has
    passed, turns **Hidden** off, makes the Publish Date the post's
    **Date** (so it shows the day it went live) and clears the Publish
    Date. Clear the date again, or move it into the past, before you
    touch the switch or save, and **Hidden** turns back off.
  - Turning **Hidden** off clears the Publish Date: the post shows as
    soon as you publish. A date already in the past is cleared when you
    save a post that is not hidden.

| Hidden | Publish Date | Result once published |
| --- | --- | --- |
| Off | (blank) | On the site within about a minute |
| On | (blank) | Hidden until you turn the switch off |
| On | future date | Scheduled: appears on that date |

The **Reading Time** that appears on each post is calculated automatically
at build time from word count — there's nothing for you to set.

## 4. Two ways to preview

### In-CMS preview (fast, slight fidelity gap)

Built into the editor as a side pane. Uses a generic Markdown renderer,
which is fine for prose but doesn't render footnotes or attribute lists
the way the live site does.

### Real-layout preview (higher fidelity)

Open <https://adamdaniel.ai/preview/?collection=posts> in a second
browser tab and snap it next to the editor. Every time you hit **Save**,
that tab updates within a frame and renders the post with the actual
`_layouts/post.html` — the same template the live site uses.

For Pages, open `/preview/?collection=pages`.

The body field's hint reminds you of these URLs while you write.

## 5. Save → review → publish

### Save, then Publish

Every change takes two steps, and the editor bar under the toolbar says
which one is next:

1. **Save** keeps your change as a draft. Nothing on the site changes.
2. **Publish** sends the draft to the site. It goes live once the
   checks pass, usually within a few minutes.

The **Hidden** switch is separate: it keeps an entry off the site even
once it is published. To take something down, turn **Hidden** on, Save,
and Publish.

### What the status words mean

Every list in `/admin` (posts, pages, tools, search results) marks
each entry with at most one word. An entry with no word is on the site.

| Word | Meaning | What to do |
| --- | --- | --- |
| **Draft** | Saved, not published yet | Open it and click Publish |
| **Publishing…** | On its way to the site | Nothing; it takes a few minutes |
| **Needs attention** | Something stopped the publish | Open it; the bar says what and who to ask |
| **Hidden** | The **Hidden** switch is on, so it is not on the site | Turn **Hidden** off, Save, Publish |
| **Scheduled for &lt;date&gt;** | **Hidden** is on and a Publish Date is set | Nothing; it appears on that date |

#### Editing on a preview branch

When you edit through a **preview admin** at
`preview-pr<N>.adamdaniel.ai/admin/`, the deploy-preview workflow has
pointed Decap at that pull request's branch, so Publish sends your
change to that preview, not to `adamdaniel.ai`. The change shows up on
`preview-pr<N>.adamdaniel.ai` once the preview redeploys (about a
minute). **It does not affect production.**

Important: **content edits made on a preview branch are not meant to
flow to production.** They exist to demonstrate / test the preview's
changes against real content. When the preview branch itself
eventually merges into `main`, drop those content edits from the
merge — keep only the structural / code changes the preview was
opened for. The admin's commit pill in the top-right shows the
current backend branch when it's not `main`, so you can spot at a
glance that you're editing on a preview.

### What Save actually does

1. **A pull request is opened** on its own branch — your changes are *not*
   pushed straight to production.
2. The PR is automatically labelled `cms/draft`.
3. A **preview environment** is built at
   `https://preview-pr<N>.adamdaniel.ai/` (the bot posts the URL as a
   PR comment within ~30 seconds). This is the full site, with your
   changes, on a real CloudFront distribution.
4. **Content-only PRs skip the visual-regression video.** When the
   diff only touches `_posts/`, `_tags/`, `_projects/`, `pages/`,
   `_e2e/`, or media uploads (`assets/images/uploads/`), the
   regression workflow does not run — the pixel diff is the *intent*
   of your edit, not a regression to flag, so the video would be pure
   noise. PRs that touch a layout, template, stylesheet, or the admin
   shell still trigger the regression video and the
   `/admin/reviews/` dashboard review.
5. **Publish** labels the PR `cms/ready`, which turns on auto-merge. As
   soon as all checks pass, the PR merges and the production deploy
   fires.

In the meantime, you can keep editing. Each Save updates the same PR.

## 6. Other content types

### Tags collection

Optional — only create a `_tags/<slug>.md` entry when you want to add a
description that shows on the tag's archive page. Posts can reference
any tag string; the site auto-generates archive pages for all of them.

Fields: **Name** (the human label, e.g. "Machine Learning"),
**Description** (one or two sentences, shown on `/tags/<slug>/`).

### Tools collection

For the interactive tools at `/tools/`. Fields:

- **Hidden** — same switch as posts; on keeps the tool off the site.
- **Title** — the tool's name.
- **URL slug** — lowercase letters, numbers and dashes; becomes
  `/tools/<slug>/`.
- **Description** — one line shown on the Tools index and the page header.
- **Featured** — toggle on to sort the tool to the top of the Tools index.
- **Embed source path** — required; the path to the app, e.g.
  `/assets/tools/<slug>/`. A tool without one publishes as an empty page.
- **Source URL** — optional link to the tool's source repository.
- **Body** — context shown below the embed.

The app itself is not uploaded through the CMS; it is added to the
repository under `assets/tools/<slug>/`, and a tool synced from its own
repository must not be hand-edited here (see "Tools section" in
[`CMS-ADMIN.md`](CMS-ADMIN.md#tools-section)).

### Pages collection

For one-off static pages outside the blog flow. Click
**Pages → New Page** to create one. Fields:

- **Hidden** — same switch as posts, first in the form; on keeps the
  page off the site.
- **Title** — the heading and browser tab title.
- **Permalink** — the URL the page lives at. Defaults to `/pages/`,
  which you finish (e.g. `/pages/colophon/`) or replace (the About page lives at `/about/`). Must start and end with
  a slash. **Don't change this on an existing page** — that breaks
  inbound links.
- **Content** — the page body in Markdown.

About Me and Contact already exist as page entries — open either to
edit. Same Save-to-PR flow as posts.

> **Historical note:** Pages used to be a fixed-list (`files:`)
> collection in the CMS — only the two pre-existing files were
> editable, and there was no way to add or remove pages from the UI.
> This is now a folder collection, so you have full create / edit /
> delete control.

## 7. Media library

All uploads land directly in `assets/images/uploads/` (one flat folder).
Browsing or re-using a previously uploaded image:

- Click any image field → **Choose Image** → search the library by
  filename, or use the standalone **Media** library to browse and
  **Copy Path**.
- Every image's public URL is `/assets/images/uploads/<filename>` —
  byte-identical to where the file is committed. That's why **Copy
  Path** gives a working URL and images never render broken. (The path
  is deliberately flat and template-free: a date-bucketed
  `media_folder` desyncs the on-disk path from the URL Decap writes
  into content and breaks **Copy Path** in the standalone Media
  library, which has no post date to expand a `{{year}}` template
  against.)

## 8. Troubleshooting

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| "Login with GitHub" loops back to the login screen | Browser blocked third-party cookies for the OAuth proxy | Allow cookies for `*.execute-api.us-east-1.amazonaws.com`, or use a different browser |
| `+ Create` button missing on a folder collection | Either you're not signed in (Decap hides write affordances when there's no GitHub token), or someone removed `create: true` / `delete: true` from `admin/config.yml` | Sign out and back in; verify the config has both flags explicitly set |
| Saved a post but it's not on the live site | It is saved but not published (the list says **Draft**), or **Hidden** is on (the list says **Hidden**) | Open it and click Publish; for Hidden, turn the **Hidden** switch off, Save, and Publish. If the list says **Needs attention**, the editor bar says what stopped it |
| Scheduled post never went live | The publish date is still in the future, or the daily job hasn't run since it passed (runs at 14:00 UTC = 9–10am ET), or the post was never published (the list says **Draft**) | Publish it if it says Draft; otherwise wait for the next daily run |
| `/preview/` tab isn't updating | The two tabs aren't on the same origin | Open the preview from `https://adamdaniel.ai/preview/...` (or the same `preview-pr<N>` host you logged into the CMS on), not localhost or a different subdomain |
| Tag pill on a post doesn't link to a styled page | Either the tag is brand-new (auto-generated archive pages have an empty description) or there's a typo | Add a `_tags/<slug>.md` entry in the Tags collection if you want a description; otherwise the page works as-is |
| Reviews dashboard hangs on "Completing authorisation…" | Old version of `admin/reviews/index.html` that doesn't echo back the OAuth handshake | Hard-refresh the dashboard tab; the fix landed in commit `50779fd` |
| Editor opens a post but every field looks read-only / Delete is greyed out | Stale browser cache of an older Decap bundle, or an OAuth state mismatch (token returns no repo write access) | First, hard-refresh the admin tab (Cmd-Shift-R). If still broken, open <https://adamdaniel.ai/admin/index-test.html> — same CMS bundle against an in-browser test backend with no OAuth in the way. The status banner says **EDITABLE** if the renderer is healthy or **FIELDS DISABLED** if there's a bundle / theme regression. If the diagnostic says EDITABLE but the real admin still doesn't accept input, the issue is in the GitHub auth round-trip — sign out, clear cookies for the admin and the OAuth proxy domain, sign in again. |

### Always-available verification: `/admin/index-test.html`

`/admin/index-test.html` ships next to the real admin and uses Decap's
in-browser `test-repo` backend — no GitHub round-trip, no OAuth, no
network. It pre-seeds a sample post with the same edge-case
front-matter shape the real admin saves (empty-string slug, empty
publish_date, etc.), and a status banner at the top inspects every
widget on every render and reports **EDITABLE** or **FIELDS DISABLED**.

You can use it to quickly answer: "is the bundle / theme broken, or
is something specific to the GitHub-backend code path broken?". It
won't help you publish content — anything you save there lives only
in your tab's memory — but it tells you immediately whether the form
renderer is healthy.

### Local-only authoring (escape hatch)

If the live admin is unusable for any reason, you can edit and
publish from your laptop. The repo's `local_backend` mode bypasses
GitHub OAuth entirely and writes directly to your working tree:

```bash
# Terminal 1 — Jekyll dev server (so /admin/ has somewhere to load from)
bundle exec jekyll serve --livereload

# Terminal 2 — Decap proxy that turns Save into a real file write. This
# repo has no root package.json, so `--yes` lets npx fetch it on demand
# (or use .cms-platform/e2e/node_modules/.bin/decap-server once the
# platform harness is installed — see AGENTS.md "Key commands").
npx --yes decap-server
```

Open <http://localhost:4000/admin/index-local.html>, click **Login**
(no real auth — `local_backend: true` accepts any keystrokes), edit
freely. Each Save lands as a real `_posts/<slug>.md` (or
`_tags/<slug>.md`, etc.) on disk. When you're done:

```bash
git add _posts/ _tags/ _tools/ pages/  # whichever you touched
git commit -m "publish: <what you wrote>"
git push origin main                      # the deploy workflow takes it from here
```

This skips the editorial-workflow PR + visual-regression review, so
use it only when the live admin is actively blocked. The `cms-smoke`
and `cms-publish-flow` Playwright specs exercise this exact flow on
every PR, so it's verified end-to-end.

## 9. What's happening behind the scenes

You don't need this to use the CMS, but for context:

- The CMS commits to a `cms/draft-…` branch, opens a PR, and labels it
  `cms/draft`.
- GitHub Actions builds a preview at `preview-pr<N>.adamdaniel.ai`. A
  visual-regression video is generated only for PRs that touch
  templates / layouts / styling / the admin shell — pure content edits
  skip it (the pixel diff is intentional, so the video adds no signal).
- **Publish** adds the `cms/ready` label, which enables auto-merge.
- When required checks pass (`e2e` + the always-fire jobs), the PR
  squash-merges to `main` with the title `publish: <PR title>`. The
  `visual-regression / approve-regression` review only gates merge
  when the workflow actually fires (template/styling changes).
- The push to `main` triggers `deploy-production.yml`, which builds with
  Jekyll, syncs to S3, and invalidates CloudFront. Post is live within
  ~1–2 minutes of merge.

The only manual steps in this entire pipeline (after you've written and
saved your content) are clicking **Publish** and, when the change
touches templates or styling, approving the visual regression in the
Reviews dashboard.
