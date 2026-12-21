#!/usr/bin/env ruby
# frozen_string_literal: true

# Regression matrix for scripts/verify-build-artifacts.rb.
#
#   bundle exec ruby scripts/test-verify-build-artifacts.rb [name-substring]
#
# Needs the site's gems (it runs `bundle exec jekyll build`); no network, no
# wall clock (dates are far in the past or far in the future), nothing written
# outside a temp directory. CI runs this matrix through the verifier's default
# entrypoint. Each matrix child passes `--artifacts-only` to prevent recursion.
# Cases run in parallel, VERIFY_MATRIX_JOBS at a time (default: one per CPU;
# 1 runs them one by one), each in its own scratch copy; output stays in case order.
#
# Two kinds of case, each applied alone to its own scratch copy of the site:
#
# * LEGITIMATE edits (`ok`): ordinary things an author, the CMS or a bot does.
#   The required check must stay GREEN on every one. A failure here means the
#   verifier is brittle.
# * NEGATIVE controls (`bad`): real defects. The verifier must exit non-zero
#   with the expected plain-English message and never with a Ruby backtrace.
#
# Exit 0 only when every case behaves as declared.

require "etc"
require "fileutils"
require "open3"
require "tmpdir"
require "nokogiri"

ROOT = File.expand_path("..", __dir__)
# VERIFY_SCRIPT points the matrix at another copy of the verifier (e.g. the previous version).
VERIFIER = ENV.fetch("VERIFY_SCRIPT", File.join(ROOT, "scripts", "verify-build-artifacts.rb"))
COPY = %w[_config.yml _data _includes _layouts _posts _tags _tools _e2e admin assets blog pages
          projects tags tools index.html 404.html robots.txt feed.xml preview.md Gemfile
          Gemfile.lock platform.lock favicon.ico apple-touch-icon.png].freeze
# SITE_VERIFY_SELF_TESTS_HANDLED is cleared for every child: a case sets it
# itself when it is the thing under test, and a value exported in the shell
# running this matrix must not change what the entrypoint cases prove.
BUNDLE_ENV = { "BUNDLE_GEMFILE" => File.join(ROOT, "Gemfile"), "JEKYLL_ENV" => "production",
               "SITE_VERIFY_SELF_TESTS_HANDLED" => nil }.freeze

CASES = []

def write(dir, path, content)
  full = File.join(dir, path)
  FileUtils.mkdir_p(File.dirname(full))
  File.write(full, content)
end

def mutate_memory_map_embed(dir)
  path = File.join(dir, "_site/tools/claude-memory-map/index.html")
  dom = Nokogiri::HTML5.parse(File.read(path))
  stage = dom.at_css("div.tool-embed")
  iframe = stage&.at_css("iframe")
  raise "case setup: the memory-map stage or iframe was not found" unless stage && iframe

  yield dom, stage, iframe
  File.write(path, dom.to_html)
end

# A file the cms-platform theme gem ships, e.g. gem_file("_includes", "header.html").
def gem_file(*parts)
  File.join(Gem.loaded_specs.fetch("cms-platform-theme").full_gem_path, *parts)
end

# Edit `_config.yml` (the `cms.nav_links` list, say); the case setup fails if nothing changed.
def edit_config(dir, from, to)
  path = File.join(dir, "_config.yml")
  text = File.read(path)
  edited = text.sub(from, to)
  raise "case setup: #{from.inspect} was not found in _config.yml" if edited == text

  File.write(path, edited)
end

def post(dir, name, front, body = "Body text.\n")
  front = { "title" => "A post" }.merge(front)
  yaml = front.map { |k, v| "#{k}: #{v}" }.join("\n")
  write(dir, "_posts/#{name}", "---\n#{yaml}\n---\n#{body}")
end

def page(dir, name, front, body = "Page body.\n")
  yaml = { "layout" => "page", "title" => "A page" }.merge(front).map { |k, v| "#{k}: #{v}" }.join("\n")
  write(dir, "pages/#{name}", "---\n#{yaml}\n---\n#{body}")
end

def tool(dir, name, front, body = "Tool body.\n")
  front = { "title" => "A tool", "published" => "true" }.merge(front).compact
  yaml = front.map { |k, v| "#{k}: #{v}" }.join("\n")
  write(dir, "_tools/#{name}", "---\n#{yaml}\n---\n#{body}")
end

def ok(name, env: {}, site: nil, verifier_args: ["--artifacts-only"], expect: [], &edit)
  CASES << { name: name, kind: :ok, edit: edit, env: env, site: site,
             verifier_args: verifier_args, expect: Array(expect) }
end

# `expect` is a Regexp (or Array of them) every one of which must match the output.
def bad(name, expect, env: {}, site: nil, verifier_args: ["--artifacts-only"], &edit)
  CASES << { name: name, kind: :bad, edit: edit, expect: Array(expect), env: env, site: site,
             verifier_args: verifier_args }
end

# --------------------------------------------------------------------------
# LEGITIMATE edits — every one must pass.
ok("baseline: the real tree, untouched") { |_d| }
ok("site-verify entrypoint runs its regression matrix", verifier_args: [],
   expect: /REGRESSION_ENTRY_RAN/) do |d|
  write(d, "scripts/test-verify-build-artifacts.rb", <<~'RUBY')
    abort "JEKYLL_NO_BUNDLER_REQUIRE leaked into the fresh process" if
      ENV.key?("JEKYLL_NO_BUNDLER_REQUIRE")
    puts "REGRESSION_ENTRY_RAN"
  RUBY
end
bad("site-verify entrypoint reports a failing regression matrix",
    [/REGRESSION_ENTRY_RAN/, /REGRESSION MATRIX:.*17/], verifier_args: []) do |d|
  write(d, "scripts/test-verify-build-artifacts.rb",
        "puts 'REGRESSION_ENTRY_RAN'\nexit 17\n")
end
bad("site-verify entrypoint fails when its regression matrix is missing",
    /REGRESSION MATRIX:.*missing/, verifier_args: []) { |_d| }
# In CI the workflow runs this matrix in its own step and tells the verifier
# so. The stand-in matrix below would fail the verifier if it ran, so these
# pass only when it is left alone.
ok("site-verify entrypoint leaves the matrix to the workflow when told it is handled",
   env: { "SITE_VERIFY_SELF_TESTS_HANDLED" => "true" }, verifier_args: [],
   expect: /regression matrix is left to the workflow/) do |d|
  write(d, "scripts/test-verify-build-artifacts.rb", "puts 'REGRESSION_ENTRY_RAN'\nexit 17\n")
end
bad("site-verify entrypoint still runs the matrix for any other value of the signal",
    [/REGRESSION_ENTRY_RAN/, /REGRESSION MATRIX:.*17/],
    env: { "SITE_VERIFY_SELF_TESTS_HANDLED" => "1" }, verifier_args: []) do |d|
  write(d, "scripts/test-verify-build-artifacts.rb", "puts 'REGRESSION_ENTRY_RAN'\nexit 17\n")
end
ok("a post with no tags") { |d| post(d, "2026-10-05-no-tags.md", {}) }
ok("a future-dated published post (future: true)") do |d|
  post(d, "2099-01-01-from-the-future.md", { "title" => "Future" })
end
ok("a future-dated post when _config.yml has future: false") do |d|
  write(d, "_config.yml", File.read(File.join(d, "_config.yml")).sub(/^future: true$/, "future: false"))
  post(d, "2099-01-01-from-the-future.md", { "title" => "Future" })
end
ok("published: false post") { |d| post(d, "2026-10-05-hidden.md", { "published" => "false" }) }
ok("cms.favicon_url set: that URL is the one icon, the Apple touch icon stays") do |d|
  write(d, "_config.yml", File.read(File.join(d, "_config.yml"))
    .sub(/^cms:\n/, "cms:\n  favicon_url: https://example.com/brand.png\n"))
end
ok("a _drafts draft") do |d|
  write(d, "_drafts/a-draft.md", "---\ntitle: Draft\n---\nNot yet.\n")
end
ok("title with quotes, colon, emoji and non-ASCII") do |d|
  post(d, "2026-10-05-weird-title.md",
       { "title" => %q("He said: \"Café ☕ 日本語 — it's fine\"") })
end
ok("non-ASCII slug in the file name") do |d|
  post(d, "2026-10-05-café-日本語.md", { "title" => "Café" }, "See [home](/).\n")
end
ok("non-ASCII slug, C locale", env: { "LC_ALL" => "C", "LANG" => "C" }) do |d|
  post(d, "2026-10-05-café-日本語.md", { "title" => "Café" })
end
ok("an explicit non-ASCII slug: in front matter") do |d|
  post(d, "2026-10-05-plain.md", { "slug" => "Ünïcode Slug" })
end
ok("tag Café (post tag + _tags entry)") do |d|
  post(d, "2026-10-05-tagged.md", { "tags" => "[Café]" })
  write(d, "_tags/café.md", "---\nname: Café\ndescription: Coffee things\n---\n")
end
ok("a tag whose slug starts with blog- (/tags/blog-x/ is not in the Blog section, #4127)") do |d|
  post(d, "2026-10-05-blog-tagged.md", { "tags" => "[blog-x]" })
end
ok("new tag with spaces and capitals") do |d|
  post(d, "2026-10-05-tagged.md", { "tags" => "[Big Data Things, GitHub Actions]" })
end
ok("page with a custom permalink and trailing slash") do |d|
  page(d, "custom.md", { "permalink" => "/custom/path/" })
end
ok("page with a custom permalink WITHOUT trailing slash") do |d|
  page(d, "custom.md", { "permalink" => "/custom/nodir" })
end
ok("page with permalink /custom/path.html") do |d|
  page(d, "custom.md", { "permalink" => "/custom/path.html" })
end
ok("pages/*.md with no permalink") { |d| page(d, "nolink.md", {}) }
ok("post with a custom permalink (with slash, and .html)") do |d|
  post(d, "2026-10-05-p1.md", { "permalink" => "/blog/custom-one/" })
  post(d, "2026-10-05-p2.md", { "permalink" => "/blog/custom-two.html" })
end
ok("_posts file with no date prefix (Jekyll ignores it)") do |d|
  write(d, "_posts/undated.md", "---\ntitle: Undated\n---\nIgnored by Jekyll.\n")
end
ok("a post whose slug is E2E-Upper (gem rule is case-sensitive: NOT a fixture)") do |d|
  post(d, "2026-10-06-E2E-Upper.md", { "title" => "Upper" })
end
ok("inline {% raw %}{{ x }}{% endraw %} in prose") do |d|
  post(d, "2026-10-05-raw.md", {}, "Use {% raw %}${{ secrets.GITHUB_TOKEN }}{% endraw %} in a step.\n")
end
ok("inline raw Liquid in a table cell") do |d|
  post(d, "2026-10-05-table.md", {},
       "| a | b |\n|---|---|\n| {% raw %}{{ github.sha }}{% endraw %} | x |\n")
end
ok("a fenced ${{ }} block as the first content (leaks into the description)") do |d|
  post(d, "2026-10-05-fenced.md", {},
       "```yaml\nenv:\n  TOKEN: ${{ secrets.GITHUB_TOKEN }}\n```\n\nAfter.\n")
end
ok("a title containing {{") do |d|
  post(d, "2026-10-05-braces.md", { "title" => %q("Why {{ matrix.os }} matters") })
end
ok("an excerpt containing {{") do |d|
  post(d, "2026-10-05-excerpt.md", { "excerpt" => %q("Use ${{ env.X }} wisely") })
end
ok("relative link to a static asset") do |d|
  write(d, "assets/files/note.txt", "hello\n")
  post(d, "2026-10-05-asset.md", {}, "[note](../../assets/files/note.txt) and [abs](/assets/files/note.txt)\n")
end
ok("anchor-only, mailto:, query-string, external links and an external iframe") do |d|
  post(d, "2026-10-05-links.md", {},
       "[a](#top) [m](mailto:a@example.com) [q](/blog/?page=2) [e](https://example.com/x)\n\n" \
       "<iframe src=\"https://example.com/embed\"></iframe>\n")
end
ok("a post with `sitemap: false`") { |d| post(d, "2026-10-05-nosm.md", { "sitemap" => "false" }) }
ok("a post with a noindex robots value (any case)") do |d|
  post(d, "2026-10-05-noidx.md", { "robots" => "NoIndex,nofollow" })
end
ok("a page with a noindex robots value") { |d| page(d, "noidx.md", { "robots" => "noindex" }) }
ok("an HTML comment holding a broken link, and an unquoted-attribute link") do |d|
  post(d, "2026-10-05-comment.md", {},
       "<!-- [gone](/nowhere/) -->\n\n<a href=/blog/>unquoted</a>\n")
end
ok("a standalone page (layout: null) with its own markup") do |d|
  write(d, "standalone.html", "---\nlayout: null\ntitle: Raw\n---\n<!doctype html><html><body>" \
                              "<a href=\"/blog/\">raw</a></body></html>\n")
end
ok("new tool, featured: true") { |d| tool(d, "t-true.md", { "featured" => "true" }) }
ok("new tool, featured: false") { |d| tool(d, "t-false.md", { "featured" => "false" }) }
ok("new tool, no featured: key (must be LISTED on /tools/)") { |d| tool(d, "t-absent.md", {}) }
ok("a hidden tool (published: false) is neither built nor listed") do |d|
  tool(d, "t-hidden.md", { "published" => "false" })
end
bad("a tool that does not state its Hidden switch", /HIDDEN SWITCH: _tools\/t-nokey\.md/) do |d|
  tool(d, "t-nokey.md", { "published" => nil })
end
ok("tool with an embedded vendored app (iframe)") do |d|
  write(d, "assets/tools/demo/index.html", "<!doctype html><title>Demo</title><p>demo</p>\n")
  tool(d, "demo.md", { "embed_src" => "/assets/tools/demo/" })
end
ok("tool with an external embed") do |d|
  tool(d, "ext.md", { "embed_src" => "https://example.com/app/" })
end
ok("image-only post") do |d|
  post(d, "2026-10-05-image.md", {}, "![logo](/assets/images/logo.svg)\n")
end
ok("the last public post is unpublished") do |d|
  Dir.glob(File.join(d, "_posts", "*.md")).each do |f|
    File.write(f, File.read(f).sub(/\A---\n/, "---\npublished: false\n"))
  end
end
ok("the last public post is deleted") do |d|
  Dir.glob(File.join(d, "_posts", "*.md")).each { |f| File.delete(f) }
end
# Review round 3.
ok("_posts emptied entirely (directory removed)") { |d| FileUtils.rm_rf(File.join(d, "_posts")) }
ok("every post future-dated while _config.yml has future: false") do |d|
  write(d, "_config.yml", File.read(File.join(d, "_config.yml")).sub(/^future: true$/, "future: false"))
  Dir.glob(File.join(d, "_posts", "*.md")).each { |f| File.delete(f) }
  post(d, "2099-01-01-later-one.md", { "title" => "Later one" })
  post(d, "2099-02-01-later-two.md", { "title" => "Later two" })
end
ok("front matter with a Ruby object tag (Jekyll's loader rejects it, the build still succeeds)") do |d|
  post(d, "2026-10-05-a.md", { "x" => "!ruby/object:OpenStruct {}" })
end
ok("front matter with a !!binary value") { |d| post(d, "2026-10-05-bin.md", { "blob" => "!!binary aGVsbG8=" }) }
ok("front matter with an anchor and alias") do |d|
  write(d, "_posts/2026-10-05-alias.md", "---\ntitle: &t Aliased\nog_title: *t\n---\nBody.\n")
end
ok("front matter with a date-typed key") do |d|
  write(d, "_posts/2026-10-05-datekey.md", "---\ntitle: Date key\n2026-01-01: new year\n---\nBody.\n")
end
ok("front matter with a very large integer") do |d|
  post(d, "2026-10-05-bigint.md", { "big" => "123456789012345678901234567890123456789" })
end
ok("front matter with duplicate keys") do |d|
  write(d, "_posts/2026-10-05-dup.md", "---\ntitle: First\ntitle: Second\n---\nBody.\n")
end
ok("a relative canonical_url: /elsewhere/") do |d|
  post(d, "2026-10-05-relcanon.md", { "canonical_url" => "/elsewhere/" })
end
# Review round 2: each of these turned the round-1 verifier red.
ok("Liquid shown in prose with a pipe (kramdown turns it into a table)") do |d|
  post(d, "2026-10-05-pipe.md", {},
       "Use the filter {% raw %}{{ page.title | escape }}{% endraw %} to escape output.\n")
end
ok("Liquid shown in prose with underscore emphasis inside") do |d|
  post(d, "2026-10-05-emph.md", {}, "Write {% raw %}{{ _foo_ }}{% endraw %} for that.\n")
end
ok("entity-escaped braces in prose") do |d|
  post(d, "2026-10-05-entity.md", {}, "Type &#123;&#123; page.title }} to print the title.\n")
end
ok("a lone {{{ shown in prose") do |d|
  post(d, "2026-10-05-triple.md", {}, "Type {% raw %}{{{% endraw %} to open a tag.\n")
end
ok("a published post with test_fixture: true (not a fixture to the gem: filename rule only)") do |d|
  post(d, "2026-10-05-flagged.md", { "test_fixture" => "true" })
end
ok("a published post with slug: e2e-thing (not a fixture to the gem: filename rule only)") do |d|
  post(d, "2026-10-05-slugged.md", { "slug" => "e2e-thing" })
end
ok("root pages whose names start with an excluded entry (docs2.md, docs2/index.html)") do |d|
  write(d, "docs2.md", "---\nlayout: page\ntitle: Docs two\n---\nExcluded by Jekyll's prefix match.\n")
  write(d, "docs2/index.html", "---\nlayout: page\ntitle: Docs two index\n---\n<p>Also excluded.</p>\n")
end
ok("canonical_url: in front matter (post and page)") do |d|
  post(d, "2026-10-05-canon.md", { "canonical_url" => "https://example.com/original/" })
  page(d, "canon.md", { "canonical_url" => "https://example.net/elsewhere/" })
end
ok("a post with title: ''") { |d| post(d, "2026-10-05-untitled.md", { "title" => "''" }) }
ok("a post whose file name is only an emoji after the date") do |d|
  post(d, "2026-10-05-🎉.md", { "title" => "Party" })
end
ok("a post with an empty body") { |d| post(d, "2026-10-05-empty.md", {}, "") }
ok("a root page with no layout key") do |d|
  write(d, "nolayout.html", "---\ntitle: No layout\n---\n<!doctype html><html><body><p>bare</p></body></html>\n")
end
ok("tool embed_src without a leading slash (relative_url adds it)") do |d|
  write(d, "assets/tools/rel/index.html", "<!doctype html><title>Rel</title><p>rel</p>\n")
  tool(d, "rel.md", { "embed_src" => "assets/tools/rel/" })
end
ok("front matter closed with `...` (Jekyll accepts it) on a post with an empty body") do |d|
  write(d, "_posts/2026-10-05-dots.md", "---\ntitle: Dots\nlayout: post\n...\n")
end
ok("invalid UTF-8 bytes in a built page do not crash the scan",
   site: ->(d) { File.open(File.join(d, "_site/blog/index.html"), "ab") { |f| f.write("\xFF\xFE".b) } }) do |d|
  post(d, "2026-10-05-bytes.md", {})
end

# --------------------------------------------------------------------------
# NEGATIVE controls — every one must fail loudly, in plain words, no backtrace.
bad("_site/sitemap.xml deleted", /MISSING FILE: _site\/sitemap\.xml was not built/,
    site: ->(d) { File.delete(File.join(d, "_site/sitemap.xml")) }) { |_d| }
bad("a nav target is gone", /NAV LINK: \/tools\/ in the main navigation is not built/,
    site: ->(d) { File.delete(File.join(d, "_site/tools/index.html")) }) { |_d| }
bad("an e2e- fixture post hand-added to feed.xml",
    /FIXTURE LEAK: test fixture _posts\/2026-10-05-e2e-fx\.md is listed in feed\.xml/,
    site: lambda { |d|
      feed = File.join(d, "_site/feed.xml")
      entry = '<entry><title>fx</title><id>https://adamdaniel.ai/blog/e2e-fx/</id>' \
              '<link rel="alternate" href="https://adamdaniel.ai/blog/e2e-fx/"/></entry>'
      File.write(feed, File.read(feed).sub("</feed>", "#{entry}</feed>"))
    }) { |d| post(d, "2026-10-05-e2e-fx.md", {}) }
bad("an empty _site/admin/config.yml", /ADMIN CONFIG: _site\/admin\/config\.yml is missing, empty/,
    site: ->(d) { File.write(File.join(d, "_site/admin/config.yml"), "") }) { |_d| }
bad("projects output is off but the admin offers Projects again (#4082)",
    /ADMIN CONFIG: _config\.yml sets `collections\.projects\.output: false` but the rendered admin config still has a `projects` collection/) do |d|
  cfg = File.join(d, "_config.yml")
  File.write(cfg, File.read(cfg).sub(/^  base_collections: .*\n/, ""))
end
bad("the Tools slug field loses its pattern (#4083)",
    /ADMIN CONFIG: the `slug` field of the Tools collection in admin\/collections\.site\.yml has no `pattern`/) do |d|
  seam = File.join(d, "admin/collections.site.yml")
  File.write(seam, File.read(seam).sub(/, pattern: \[.*?\] \}/, " }"))
end
bad("the Tools embed_src field stops being required (#4116)",
    /ADMIN CONFIG: the `embed_src` field of the Tools collection in admin\/collections\.site\.yml is not `required: true`/) do |d|
  seam = File.join(d, "admin/collections.site.yml")
  File.write(seam, File.read(seam).sub(/(name: embed_src,[^}]*?)required: true/, '\1required: false'))
end
bad("a Tools card title goes back to <h3>, skipping a level under the page <h1>",
    %r{TOOLS HEADINGS: _site/tools/index\.html card titles are \["h3"\], not h2}) do |d|
  f = File.join(d, "tools/index.html")
  html = File.read(f)
  edited = html.gsub(%r{<(/?)h2>}, '<\\1h3>')
  raise "case setup: no <h2> card title in tools/index.html" if edited == html

  File.write(f, edited)
end
bad("the Tools index goes back to the wide container (#4115)",
    %r{TOOLS LAYOUT: _site/tools/index\.html has an element with class `container--wide`}) do |d|
  f = File.join(d, "tools/index.html")
  File.write(f, File.read(f).sub('<div class="container">', '<div class="container container--wide">'))
end
# The icon <link>s are the theme's favicon.html, so these strip one from the built home page.
bad("the home page stops linking the Apple touch icon",
    /FAVICON LINK: _site\/index\.html has no <link rel="apple-touch-icon"/,
    site: lambda { |d|
      path = File.join(d, "_site/index.html")
      html = File.read(path)
      stripped = html.sub(%r{<link rel="apple-touch-icon" href="/apple-touch-icon\.png">}, "")
      raise "case setup: the Apple touch icon link was not found" if stripped == html

      File.write(path, stripped)
    }) { |_d| }
bad("the home page stops linking favicon.ico",
    %r{FAVICON LINK: _site/index\.html must link /favicon\.ico, then /assets/favicon\.svg.*found \["/assets/favicon\.svg"\]},
    site: lambda { |d|
      path = File.join(d, "_site/index.html")
      html = File.read(path)
      stripped = html.sub(%r{<link rel="icon" href="/favicon\.ico" sizes="32x32">}, "")
      raise "case setup: the favicon.ico link was not found" if stripped == html

      File.write(path, stripped)
    }) { |_d| }
bad("favicon.svg falls back to the theme placeholder",
    /FAVICON: _site\/assets\/favicon\.svg is not the site's AD monogram/) { |d| File.delete(File.join(d, "assets/favicon.svg")) }
bad("favicon.svg has `--` inside an XML comment (not well-formed, browsers cannot decode it)",
    /FAVICON: _site\/assets\/favicon\.svg is not well-formed XML/) do |d|
  f = File.join(d, "assets/favicon.svg")
  File.write(f, File.read(f).sub("<!--", "<!-- tokens --bg-1 and --accent;"))
end
bad("favicon.svg draws the letters with <text> (a tab has no Fira Code to draw it)",
    /FAVICON SVG: _site\/assets\/favicon\.svg must draw the letters as one filled #d8e4ff <path>/) do |d|
  f = File.join(d, "assets/favicon.svg")
  File.write(f, File.read(f).sub(/<path fill="#d8e4ff"[^>]*\/>/, '<text x="32" y="43" fill="#d8e4ff">AD</text>'))
end
bad("apple-touch-icon.png is not a 180x180 PNG",
    /FAVICON: _site\/apple-touch-icon\.png is missing or not a 180x180 PNG/,
    site: ->(d) { File.binwrite(File.join(d, "_site/apple-touch-icon.png"), "not a png") }) { |_d| }
bad("favicon.ico lacks the 16 px image",
    /FAVICON: _site\/favicon\.ico is missing or is not an ICO of PNG images with 16 and 32 px entries/,
    site: ->(d) { File.binwrite(File.join(d, "_site/favicon.ico"), "\x00\x00\x01\x00\x00\x00".b) }) { |_d| }
# #4127: the nav must keep the theme header's aria-current contract. The header
# is the gem's; a `cms.nav_links` url without its trailing slash matches only
# its exact page, so /tools/ itself and every page under it lose the state.
bad("a nav_links url without its trailing slash drops aria-current (#4127)",
    %r{NAV CURRENT: the /tools/ link in the main navigation has the wrong aria-current/active state.*: /tools/ has aria-current=nil}) do |d|
  edit_config(d, /^(\s+url: \/tools)\/$/, '\1')
end
bad("a nav_links url without its trailing slash, with tools sorting before /tools/index.html (#4608)",
    %r{NAV CURRENT: the /tools/ link in the main navigation has the wrong aria-current/active state.*: /tools/ has aria-current=nil}) do |d|
  %w[aa ab ac ad].each { |slug| tool(d, "#{slug}.md", {}) }
  edit_config(d, /^(\s+url: \/tools)\/$/, '\1')
end
# Whole-segment matching: /blogroll/ is not under /blog/ (the old override's
# `page.url contains '/blog'` lit it). The gem cannot be configured into that
# bug, so this lights Blog on the built page.
bad("the Blog link lights up on /blogroll/, which is not under /blog/ (#4127)",
    %r{NAV CURRENT: the /blog/ link .*/blogroll/ has aria-current="true" class="active" \(expected nil, without class "active"\)},
    site: lambda { |d|
      path = File.join(d, "_site/blogroll/index.html")
      html = File.read(path)
      lit = html.sub(%r{<a href="/blog/"\s*>Blog</a>}, '<a href="/blog/" class="active" aria-current="true">Blog</a>')
      raise "case setup: the plain Blog nav link was not found on /blogroll/" if lit == html

      File.write(path, lit)
    }) { |d| page(d, "blogroll.md", { "title" => "Blogroll", "permalink" => "/blogroll/" }) }
# cms-platform#757: the gem's Blog link is current on the tag archives too.
bad("the Blog link loses aria-current on /tags/ (cms-platform#757)",
    %r{NAV CURRENT: the /blog/ link .*/tags/ has aria-current=nil class=nil \(expected "true", with class "active"\)},
    site: lambda { |d|
      path = File.join(d, "_site/tags/index.html")
      html = File.read(path)
      plain = html.sub(%r{<a href="/blog/" class="active" aria-current="true">Blog</a>}, '<a href="/blog/">Blog</a>')
      raise "case setup: the current Blog nav link was not found on /tags/" if plain == html

      File.write(path, plain)
    }) { |_d| }
bad("the About nav link loses aria-current on /about/ (#4118)",
    %r{NAV CURRENT: the /about/ link .*/about/ has aria-current=nil},
    site: lambda { |d|
      path = File.join(d, "_site/about/index.html")
      html = File.read(path)
      stripped = html.sub(/ aria-current="page"(>About<)/, "\\1")
      raise "case setup: the About nav link with aria-current was not found" if stripped == html

      File.write(path, stripped)
    }) { |_d| }
bad("a link to a missing page",
    %r{BROKEN LINK: /nowhere/ is not built \(linked from /blog/lnk/ \(source: _posts/2026-10-05-lnk\.md\)}) do |d|
  post(d, "2026-10-05-lnk.md", {}, "[x](/nowhere/)\n")
end
bad("a literal unresolved {{ }} injected through a layout/include",
    /UNRESOLVED LIQUID: _site\/blog\/plain-words\/index\.html contains "\{\{ site\.nonexistent_thing \}\}"/) do |d|
  post(d, "2026-10-05-plain-words.md", {}, "Nothing but plain words here.\n")
  # A site override of the gem's header that leaks raw Liquid on every page.
  write(d, "_includes/header.html",
        "{% raw %}{{ site.nonexistent_thing }}{% endraw %}\n#{File.read(gem_file('_includes', 'header.html'))}")
end
bad("a literal unresolved {% %} injected through a tool layout",
    /UNRESOLVED LIQUID: _site\/tools\/plain-tool\/index\.html contains "\{% oops %\}"/) do |d|
  tool(d, "plain-tool.md", {}, "A plain tool description.\n")
  path = File.join(d, "_layouts/tool.html")
  File.write(path, File.read(path).sub(/^---\n.*?\n---\n/m) { |fm| "#{fm}{% raw %}{% oops %}{% endraw %}\n" })
end
bad("the post layout drops the post body",
    %r{POST BODY: _posts/2026-10-05-body-case\.md has text but the post-content block of /blog/body-case/ is empty}) do |d|
  post(d, "2026-10-05-body-case.md", {}, "A paragraph of ordinary words.\n")
  gem_layout = File.join(Gem.loaded_specs.fetch("cms-platform-theme").full_gem_path, "_layouts", "post.html")
  write(d, "_layouts/post.html", File.read(gem_layout).sub("{{ content }}", ""))
end
bad("/blog/ drops its post list",
    %r{BLOG LIST: /blog/ links to none of the \d+ published posts}) do |d|
  f = File.join(d, "blog/index.html")
  File.write(f, File.read(f).sub("{% for post in published_posts %}", "{% for post in published_posts limit: 0 %}"))
end
bad("a page body that opens a second <main> inside the layout's <main>",
    %r{LANDMARK: _site/nested/index\.html has 2 <main> elements}) do |d|
  page(d, "nested.md", { "permalink" => "/nested/" }, "<main>Nested.</main>\n")
end
ok("a <main> shown as code in a page body is not a landmark") do |d|
  page(d, "main-code.md", {}, "Write `<main>` once per page.\n")
end
bad("<title> stripped from built HTML",
    %r{TITLE: _site/tools/index\.html has no <title> element},
    site: lambda { |d|
      f = File.join(d, "_site/tools/index.html")
      File.write(f, File.read(f).sub(%r{<title>.*?</title>}m, ""))
    }) { |_d| }
bad("corrupt XML in the feed is a FAIL line, not a backtrace",
    /FEED: _site\/feed\.xml is not a valid Atom feed.*_site\/feed\.xml is not well-formed XML/,
    site: ->(d) { f = File.join(d, "_site/feed.xml"); File.write(f, File.read(f).sub("</feed>", "")) }) { |_d| }
bad("corrupt YAML in the admin config",
    /ADMIN CONFIG: .*_site\/admin\/config\.yml is not valid YAML/,
    site: ->(d) { File.write(File.join(d, "_site/admin/config.yml"), "backend: [unclosed\n  x: : :\n") }) { |_d| }
bad("a wrong canonical",
    %r{canonical: expected https://adamdaniel\.ai/blog/, found \["https://adamdaniel\.ai/elsewhere/"\] in _site/blog/index\.html \(source: blog/index\.html\)},
    site: lambda { |d|
      f = File.join(d, "_site/blog/index.html")
      File.write(f, File.read(f).gsub(%r{(<link rel="canonical" href=")[^"]*}, '\1https://adamdaniel.ai/elsewhere/'))
    }) { |_d| }
ok("social.links removed from _config.yml") do |d|
  cfg = File.join(d, "_config.yml")
  File.write(cfg, File.read(cfg, encoding: "UTF-8").sub(/^social:\n(?:[ \t]+.*\n|[ \t]*\n)*/, ""))
end
bad("the home page JSON-LD loses its sameAs list",
    %r{SAMEAS: expected _site/index\.html JSON-LD sameAs \[.*linkedin\.com/in/adam-s-daniel.*\] \(_config\.yml social\.links\), found nil},
    site: lambda { |d|
      f = File.join(d, "_site/index.html")
      File.write(f, File.read(f, encoding: "UTF-8").sub(/,?\s*"sameAs":\s*\[[^\]]*\]/, ""))
    }) { |_d| }
bad("a public post missing from sitemap.xml",
    /SITEMAP: public post \/blog\/p\/ is missing from sitemap\.xml \(check its front matter for sitemap: false or a noindex robots value/,
    site: lambda { |d|
      f = File.join(d, "_site/sitemap.xml")
      File.write(f, File.read(f).gsub(%r{<url>\s*<loc>[^<]*/blog/p/</loc>.*?</url>}m, ""))
    }) { |d| post(d, "2026-10-05-p.md", {}) }
bad("a raw /assets/tools/ app page listed in sitemap.xml",
    %r{SITEMAP: sitemap\.xml lists a raw /assets/tools/ app page},
    site: lambda { |d|
      f = File.join(d, "_site/sitemap.xml")
      File.write(f, File.read(f).sub("</urlset>",
        "<url><loc>https://adamdaniel.ai/assets/tools/claude-memory-map/</loc></url></urlset>"))
    }) { |_d| }
bad("front matter that is not valid YAML is a FAIL line naming the file",
    %r{BAD FRONT MATTER: _posts/2026-10-05-badyaml\.md is not valid YAML}) do |d|
  write(d, "_posts/2026-10-05-badyaml.md", "---\ntitle: Why: this breaks\ntags: [a\n---\nBody\n")
end
ok("collection permalink with :year/:month placeholders (site-wide `permalink:` edited)") do |d|
  write(d, "_config.yml", File.read(File.join(d, "_config.yml")).sub("permalink: /blog/:slug/", "permalink: /blog/:year/:slug/"))
end
bad("exclude: [_posts] in _config.yml makes every post vanish",
    /POSTS NOT READ: _posts\/ holds \d+ post file\(s\) but Jekyll read none of them.*`exclude`.*`include`.*`collections`/) do |d|
  write(d, "_config.yml", File.read(File.join(d, "_config.yml")).sub(/^exclude:\n/, "exclude:\n  - _posts\n"))
end
# The home page excerpts (and links) every recent post, so it is exempt while
# one of them has a brace in it; drop the one real post that does.
bad("unresolved Liquid leaking into the home page (no linked post has braces)",
    /UNRESOLVED LIQUID: _site\/index\.html contains "\{\{ home_leak \}\}"/) do |d|
  Dir.glob(File.join(d, "_posts", "*gha-bench*")).each { |f| File.delete(f) }
  write(d, "_includes/home-leak.html", "{% raw %}{{ home_leak }}{% endraw %}\n")
  f = File.join(d, "index.html")
  File.write(f, "#{File.read(f).chomp}\n{% include home-leak.html %}\n")
end
bad("unresolved Liquid leaking into feed.xml chrome",
    /UNRESOLVED LIQUID: feed\.xml contains "\{\{ feed_leak \}\}"/) do |d|
  f = File.join(d, "feed.xml")
  File.write(f, File.read(f).sub(%r{<title[^>]*>}) { |t| "#{t}{% raw %}{{ feed_leak }}{% endraw %}" })
end
GHA_POST = "_posts/2026-05-12-introducing-gha-bench.md"
ok("the GHA-bench widget with different default slider weights (still 100)") do |d|
  f = File.join(d, GHA_POST)
  File.write(f, File.read(f).sub('id="bws-duration" min="0" max="100" step="0.5" value="17.5"',
                                 'id="bws-duration" min="0" max="100" step="0.5" value="25"')
                            .sub('id="bws-cost" min="0" max="100" step="0.5" value="17.5"',
                                 'id="bws-cost" min="0" max="100" step="0.5" value="10"'))
end
bad("GHA-bench phone Model cells retain the full desktop labels (#4114)",
    /WIDGET WEIGHTS: \/blog\/introducing-gha-bench\/.*Model column is missing opus-4\.7·1m·med/) do |d|
  f = File.join(d, GHA_POST)
  src = File.read(f)
  cell = '"<td>" + model + "</td>" +'
  raise "case setup: the responsive Model cell was not found" unless src.include?(cell)
  File.write(f, src.sub(cell, '"<td>" + r[1] + "</td>" +'))
end
bad("GHA-bench sliders that stop handing out the rounding remainder total less than 100",
    /WIDGET WEIGHTS: \/blog\/introducing-gha-bench\/.*total \d+(\.\d+)?, not 100/) do |d|
  f = File.join(d, GHA_POST)
  src = File.read(f)
  raise "the widget no longer hands out the remainder with .slice(0, leftover)" unless src.include?(".slice(0, leftover)")
  File.write(f, src.sub(".slice(0, leftover)", ".slice(0, 0)"))
end
bad("a tool whose embedded app is missing is reported once",
    /TOOL EMBED: _tools\/gone\.md embeds \/assets\/tools\/gone\/ but that app is not built/) do |d|
  tool(d, "gone.md", { "embed_src" => "/assets/tools/gone/" })
end
bad("the tool layout pins the embed stage to the content column (#4117)",
    [%r{TOOL EMBED: /tools/narrow/ \(_tools/narrow\.md\)},
     /does not preserve the viewport-centered embed stage.*width=nil/]) do |d|
  write(d, "assets/tools/narrow/index.html", "<!doctype html><title>Narrow</title><p>narrow</p>\n")
  tool(d, "narrow.md", { "embed_src" => "/assets/tools/narrow/" })
  path = File.join(d, "_layouts/tool.html")
  layout = File.read(path)
  stripped = layout.sub(" width: min(1400px, 100vw - 3rem);", "")
  raise "case setup: the stage width declaration was not found in _layouts/tool.html" if \
    stripped == layout
  File.write(path, stripped)
end

bad("the tool layout loses the phone open link (UX 21)",
    /TOOL PHONE: \/tools\/claude-memory-map\/.*found 0/,
    site: lambda { |d|
      path = File.join(d, "_site/tools/claude-memory-map/index.html")
      File.write(path, File.read(path).gsub("tool-open-phone", "tool-open-gone"))
    }) { |_d| }
bad("the tool layout stops carrying the address fragment onto its open links (#5921)",
    /TOOL LINK HASH: \/tools\/claude-memory-map\/.*found 0/,
    site: lambda { |d|
      path = File.join(d, "_site/tools/claude-memory-map/index.html")
      html = File.read(path)
      stripped = html.sub("e.currentTarget.hash = location.hash;", "")
      raise "case setup: the fragment carrier was not found in the built tool page" if stripped == html
      File.write(path, stripped)
    }) { |_d| }
bad("the tool layout stops hiding the iframe under 700px (UX 21)",
    /TOOL PHONE: \/tools\/evals\/.*found false/,
    site: lambda { |d|
      path = File.join(d, "_site/tools/evals/index.html")
      File.write(path, File.read(path).gsub("max-width: 699.98px", "max-width: 99px"))
    }) { |_d| }
bad("the tool layout hides the iframe at every width, outside the phone block (UX 21)",
    /TOOL PHONE: \/tools\/evals\/.*found false/,
    site: lambda { |d|
      path = File.join(d, "_site/tools/evals/index.html")
      File.write(path, File.read(path).sub("</style>", ".tool-embed { display: none; }\n</style>"))
    }) { |_d| }
bad("a comment that mentions the phone hide does not count as the rule (UX 21)",
    /TOOL PHONE: \/tools\/evals\/.*found false/,
    site: lambda { |d|
      path = File.join(d, "_site/tools/evals/index.html")
      html = File.read(path).sub(/(\.tool-embed \{ )display: none;( \})/, "\\1display: block;\\2 /* .tool-embed { display: none } */")
      File.write(path, html)
    }) { |_d| }
bad("the tool layout goes back to a fixed 85vh frame (UX 21)",
    /TOOL FRAME: \/tools\/evals\//,
    site: lambda { |d|
      path = File.join(d, "_site/tools/evals/index.html")
      File.write(path, File.read(path).gsub(/height:\s*calc\(100d?vh[^;]*;/, "height: 85vh;"))
    }) { |_d| }

bad("a matching iframe detached from its embed stage (#4117)",
    /TOOL EMBED:.*does not preserve the viewport-centered embed stage/,
    site: lambda { |d|
      mutate_memory_map_embed(d) { |_dom, stage, iframe| stage.add_next_sibling(iframe.unlink) }
    }) { |_d| }

bad("a decoy embed stage contains another src while the matching iframe is outside (#4117)",
    /TOOL EMBED:.*does not preserve the viewport-centered embed stage/,
    site: lambda { |d|
      mutate_memory_map_embed(d) do |_dom, stage, iframe|
        decoy = iframe.dup
        decoy["src"] = "https://example.com/other-app/"
        stage.add_child(decoy)
        stage.add_next_sibling(iframe.unlink)
      end
    }) { |_d| }

bad("another matching iframe is outside the guarded embed stage (#4117)",
    /TOOL EMBED:.*does not preserve the viewport-centered embed stage/,
    site: lambda { |d|
      mutate_memory_map_embed(d) { |_dom, stage, iframe| stage.add_next_sibling(iframe.dup) }
    }) { |_d| }

[
  ["an unstyled iframe wrapper", {}, 1],
  ["a 300px-wide iframe wrapper", { "style" => "width:300px" }, 1],
  ["a max-width-constrained iframe wrapper", { "style" => "max-width:300px" }, 1],
  ["a class-constrained iframe wrapper", { "class" => "narrow-embed" }, 1],
  ["a multi-level iframe wrapper", { "style" => "width:300px" }, 2]
].each do |name, attributes, levels|
  bad("#{name} inside its embed stage (#4117)",
      /TOOL EMBED:.*does not preserve the viewport-centered embed stage/,
      site: lambda { |d|
        mutate_memory_map_embed(d) do |dom, stage, iframe|
          if attributes["class"]
            style = Nokogiri::XML::Node.new("style", dom)
            style.content = ".narrow-embed { width:300px; }"
            dom.at_css("head").add_child(style)
          end
          parent = stage
          levels.times do
            wrapper = Nokogiri::XML::Node.new("div", dom)
            attributes.each { |key, value| wrapper[key] = value }
            parent.add_child(wrapper)
            parent = wrapper
          end
          parent.add_child(iframe.unlink)
        end
      }) { |_d| }
end

%w[stage iframe].each do |element|
  %w[max-width max-inline-size].each do |property|
    [
      ["a narrow #{property}", "#{property}:300px"],
      ["an important narrow #{property} before normal none",
       "#{property}:300px !important; #{property}:none"]
    ].each do |description, styles|
      bad("embed size cap: #{element} has #{description} (#4117)",
          /TOOL EMBED:.*does not preserve the viewport-centered embed stage/,
          site: lambda { |d|
            mutate_memory_map_embed(d) do |_dom, stage, iframe|
              node = element == "stage" ? stage : iframe
              node["style"] = "#{node['style']}; #{styles}"
            end
          }) { |_d| }
    end
  end

  [
    ["explicit none", "max-width:none; max-inline-size:none"],
    ["important none before normal narrow caps",
     "max-width:none !important; max-inline-size:none !important; " \
     "max-width:300px; max-inline-size:300px"]
  ].each do |description, styles|
    ok("embed size cap: #{element} accepts #{description} (#4117)", site: lambda { |d|
      mutate_memory_map_embed(d) do |_dom, stage, iframe|
        node = element == "stage" ? stage : iframe
        node["style"] = "#{node['style']}; #{styles}"
      end
    }) { |_d| }
  end
end

%w[stage iframe].each do |element|
  width = element == "stage" ? "min(1400px, 100vw - 3rem)" : "100%"
  [
    [:bad, "appended narrow logical width", nil, "inline-size:300px"],
    [:ok, "earlier narrow logical width before correct physical width",
     "inline-size:300px; width:#{width}", nil],
    [:bad, "important narrow logical width before normal physical width",
     "inline-size:300px !important; width:#{width}", nil],
    [:ok, "important correct physical width before normal narrow logical width",
     "width:#{width} !important; inline-size:300px", nil],
    [:ok, "last important correct physical width after important narrow logical width",
     "inline-size:300px !important; width:#{width} !important", nil],
    [:bad, "last important narrow logical width after important correct physical width",
     "width:#{width} !important; inline-size:300px !important", nil],
    [:bad, "last normal narrow physical width after correct logical width",
     "inline-size:#{width}; width:300px", nil],
    [:ok, "important correct logical width before normal narrow physical width",
     "inline-size:#{width} !important; width:300px", nil],
    [:bad, "mixed-case spaced important narrow logical width before normal logical width",
     "inline-size:300px ! ImPoRtAnT ; inline-size:#{width}", nil],
    [:ok, "mixed-case spaced important correct logical width before normal logical width",
     "inline-size:#{width} ! ImPoRtAnT ; inline-size:300px", nil],
    [:ok, "last normal correct logical width", "inline-size:300px; inline-size:#{width}", nil],
    [:bad, "last normal narrow logical width", "inline-size:#{width}; inline-size:300px", nil],
    [:ok, "last important correct logical width",
     "inline-size:300px !important; inline-size:#{width} ! ImPoRtAnT", nil],
    [:bad, "last important narrow logical width",
     "inline-size:#{width} !important; inline-size:300px ! ImPoRtAnT", nil],
    [:ok, "equivalent logical alias alone", "INLINE-SIZE : #{width}", nil],
    [:ok, "appended correct logical alias", nil, "inline-size:#{width}"]
  ].each do |kind, description, replacement, appended|
    mutation = lambda do |d|
      mutate_memory_map_embed(d) do |_dom, stage, iframe|
        node = element == "stage" ? stage : iframe
        if replacement
          # These are lexical tokens in the known inline contract; DOM selection
          # above determines the element whose rendered styles are changed.
          retained = node["style"].split(";").reject do |declaration|
            %w[width inline-size].include?(declaration.split(":", 2).first.to_s.strip.downcase)
          end
          node["style"] = "#{retained.join(';')}; #{replacement}"
        else
          node["style"] = "#{node['style']}; #{appended}"
        end
      end
    end
    name = "embed logical width: #{element} #{description} (#4117)"
    if kind == :ok
      ok(name, site: mutation) { |_d| }
    else
      bad(name, /TOOL EMBED:.*does not preserve the viewport-centered embed stage/,
          site: mutation) { |_d| }
    end
  end
end

ok("fake detached iframes in comments and script text are ignored (#4117)", site: lambda { |d|
  mutate_memory_map_embed(d) do |dom, stage, iframe|
    stage.add_next_sibling(Nokogiri::XML::Comment.new(dom, iframe.to_html))
    script = Nokogiri::XML::Node.new("script", dom)
    script["type"] = "application/json"
    script.content = iframe.to_html.inspect
    stage.add_next_sibling(script)
  end
}) { |_d| }

[
  ["a narrow min() stage with a misleading large pixel value",
   "width: min(1400px, 100vw - 3rem);", "width: min(780px, 1400px);"],
  ["a final narrow width overriding the stage width",
   "width: min(1400px, 100vw - 3rem);", "width: min(1400px, 100vw - 3rem); width: 780px;"],
  ["an important narrow width overriding a later normal width",
   "width: min(1400px, 100vw - 3rem);",
   "width: 780px !important; width: min(1400px, 100vw - 3rem);"],
  ["a mixed-case spaced important width overriding a later normal width",
   "width: min(1400px, 100vw - 3rem);",
   "width: 780px ! ImPoRtAnT ; width: min(1400px, 100vw - 3rem);"],
  ["a comment hiding an important narrow width from the lexical contract",
   "width: min(1400px, 100vw - 3rem);",
   "width: 780px !important /* priority */; width: min(1400px, 100vw - 3rem);"],
  ["a mixed-case spaced important iframe width overriding a later normal width",
   "width:100%;", "width: 300px ! ImPoRtAnT ; width:100%;"],
  ["an important centering offset overriding a later normal offset",
   "left: 50%;", "left: 0 ! important ; left: 50%;"],
  ["a later important narrow width overriding an earlier important width",
   "width: min(1400px, 100vw - 3rem);",
   "width: min(1400px, 100vw - 3rem) !important; width: 780px ! Important;"],
  ["an invalid stage width containing a large pixel token",
   "width: min(1400px, 100vw - 3rem);", "width: var(--missing, 1400pxx);"],
  ["a stage without its centering transform", "transform: translateX(-50%);", ""],
  ["a stage without relative positioning", "position: relative;", ""],
  ["a stage without its horizontal centering offset", "left: 50%;", ""],
  ["a narrow iframe inside the wide stage", "width:100%;", "width:300px;"]
].each do |name, original, replacement|
  bad("#{name} (#4117)",
      [%r{TOOL EMBED: /tools/claude-memory-map/},
       /does not preserve the viewport-centered embed stage/]) do |d|
    path = File.join(d, "_layouts/tool.html")
    layout = File.read(path)
    changed = layout.sub(original, replacement)
    raise "case setup: #{original.inspect} was not found in _layouts/tool.html" if changed == layout

    File.write(path, changed)
  end
end

ok("equivalent spacing and final declarations preserve the embed stage (#4117)") do |d|
  path = File.join(d, "_layouts/tool.html")
  layout = File.read(path)
  File.write(path, layout.sub("width: min(1400px, 100vw - 3rem);",
                             "width: 780px; WIDTH : min(1400px,   100vw - 3rem);")
                         .sub("position: relative;", "position: static; position : relative ;")
                         .sub("left: 50%;", "left: 0; left : 50% ;")
                         .sub("transform: translateX(-50%);",
                              "transform: none; transform : translateX(-50%) ;")
                         .sub("width:100%;", "width:300px; width : 100% ;")
                         .sub("margin: 1.5rem 0;", "margin: 2rem 0;"))
end

ok("an important correct width wins over a later normal narrow width (#4117)") do |d|
  path = File.join(d, "_layouts/tool.html")
  layout = File.read(path)
  File.write(path, layout.sub("width: min(1400px, 100vw - 3rem);",
                             "width: min(1400px, 100vw - 3rem) ! ImPoRtAnT; width: 780px;"))
end

ok("a later important correct width wins over an earlier important narrow width (#4117)") do |d|
  path = File.join(d, "_layouts/tool.html")
  layout = File.read(path)
  File.write(
    path,
    layout.sub("width: min(1400px, 100vw - 3rem);",
               "width: 780px !important; width: min(1400px, 100vw - 3rem) !important;")
  )
end

ok("important iframe and centering declarations win over later normal declarations (#4117)") do |d|
  path = File.join(d, "_layouts/tool.html")
  layout = File.read(path)
  layout = layout.sub("position: relative;", "position: relative !important; position: static;")
  layout = layout.sub("left: 50%;", "left: 50% !important; left: 0;")
  layout = layout.sub("width: min(1400px, 100vw - 3rem);",
                      "width: min(1400px, 100vw - 3rem) !important; width: 780px;")
  layout = layout.sub("transform: translateX(-50%);",
                      "transform: translateX(-50%) !important; transform: none;")
  layout = layout.sub("width:100%;", "width:100% !important; width:300px;")
  File.write(path, layout)
end

ok("a custom tool layout may choose its own embed stage (#4117)") do |d|
  write(d, "assets/tools/custom/index.html", "<!doctype html><title>Custom</title><p>Custom</p>\n")
  write(d, "_layouts/custom-tool.html", <<~HTML)
    ---
    layout: default
    ---
    <h1>{{ page.title }}</h1>
    <iframe src="{{ page.embed_src | relative_url }}" title="{{ page.title }}"></iframe>
    {{ content }}
  HTML
  tool(d, "custom.md", { "layout" => "custom-tool", "embed_src" => "/assets/tools/custom/" })
end

# --------------------------------------------------------------------------
def run(cmd, env: {}, chdir: ROOT)
  out, status = Open3.capture2e(BUNDLE_ENV.merge(env), *cmd, chdir: chdir)
  [out, status]
end

def build_and_verify(scratch, base, env, site_hook, verifier_args)
  FileUtils.rm_rf(scratch)
  FileUtils.cp_r(base, scratch)
  yield scratch
  out, status = run(["bundle", "exec", "jekyll", "build", "--source", scratch, "--destination",
                     File.join(scratch, "_site"), "-q"])
  raise "jekyll build failed in the scratch copy:\n#{out}" unless status.success?

  site_hook&.call(scratch)
  run(["ruby", File.join(scratch, "scripts", "verify-build-artifacts.rb"), *verifier_args],
      env: env, chdir: scratch)
end

# One case in its own scratch dir, removed afterwards: its PASS/FAIL line (and
# excerpt) as text, so the caller can print every case in order.
def run_case(c, i, scratch, base)
  out, status = build_and_verify(scratch, base, c[:env] || {}, c[:site], c[:verifier_args]) do |d|
    c[:edit]&.call(d)
  end
  backtrace = out.match?(/\.rb:\d+:in [`']/) || out.include?("(RuntimeError)")
  fail_lines = out.lines.grep(/^  FAIL /)
  good =
    if c[:kind] == :ok
      status.success? && !backtrace && out.include?("build-artifact assertions passed") &&
        c[:expect].all? { |re| out.match?(re) }
    else
      !status.success? && !backtrace && !fail_lines.empty? &&
        c[:expect].all? { |re| out.match?(re) }
    end
  count = out[/All (\d+) build-artifact/, 1] || out[/(\d+) of (\d+) assertion/, 2]
  text = format("%-4s %-3d %s%s\n", good ? "PASS" : "FAIL", i + 1, c[:name],
                count ? " [#{count} assertions]" : "")
  unless good
    excerpt = out.lines.grep(/FAIL|raised|\.rb:|passed/).first(8).map { |l| "       #{l}" }.join
    text += excerpt.end_with?("\n") ? excerpt : "#{excerpt}\n"
  end
  [good, text]
ensure
  FileUtils.rm_rf(scratch)
end

filter = ARGV.first
selected = CASES.each_index.select { |i| !filter || CASES[i][:name].include?(filter) }
jobs = Integer(ENV.fetch("VERIFY_MATRIX_JOBS", ""), exception: false)
jobs = Etc.nprocessors unless jobs&.positive?
jobs = jobs.clamp(1, [selected.size, 1].max)
results = []
Dir.mktmpdir("verify-matrix-") do |tmp|
  base = File.join(tmp, "base")
  FileUtils.mkdir_p(base)
  COPY.each { |p| FileUtils.cp_r(File.join(ROOT, p), File.join(base, p)) }
  FileUtils.mkdir_p(File.join(base, "scripts"))
  FileUtils.cp(VERIFIER, File.join(base, "scripts", "verify-build-artifacts.rb"))
  # Helper the verifier shells out to (the GHA-bench widget's weight check).
  FileUtils.cp(File.join(ROOT, "scripts", "check-bws-widget.js"), File.join(base, "scripts", "check-bws-widget.js"))

  # Workers pull case indexes in order and hand back [index, [good, text]] or
  # [index, exception]. The main thread prints the finished in-order prefix,
  # so the output matches a one-at-a-time run byte for byte.
  todo = Queue.new
  selected.each { |i| todo << i }
  todo.close
  done = Queue.new
  workers = Array.new(jobs) do
    Thread.new do
      while (i = todo.pop)
        begin
          done << [i, run_case(CASES[i], i, File.join(tmp, "case-#{i}"), base)]
        rescue Exception => e # rubocop:disable Lint/RescueException -- re-raised by the main thread
          done << [i, e]
        end
      end
    end
  end

  finished = {}
  error_at = nil
  selected.each do |i|
    finished.merge!([done.pop].to_h) until finished.key?(i)
    outcome = finished.delete(i)
    if outcome.is_a?(Exception)
      # Stop handing out cases (every earlier one is printed), let the running ones finish, re-raise.
      todo.clear
      error_at = outcome
      break
    end
    print outcome[1]
    results << outcome[0]
  end
  workers.each(&:join)
  raise error_at if error_at
end

puts
passed = results.count(true)
puts "#{passed}/#{results.size} regression cases behaved as declared " \
     "(#{CASES.count { |c| c[:kind] == :ok }} legitimate edits must pass, " \
     "#{CASES.count { |c| c[:kind] == :bad }} negative controls must fail)."
exit(passed == results.size && !results.empty? ? 0 : 1)
