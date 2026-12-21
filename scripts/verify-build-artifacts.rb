#!/usr/bin/env ruby
# frozen_string_literal: true

# Post-build verifier for adamdaniel.ai: asserts properties of the BUILT
# `_site/` that this site promises and that a broken build, layout, plugin or
# platform bump could silently take away.
#
#   bundle exec jekyll build
#   ruby scripts/verify-build-artifacts.rb
#   ruby scripts/verify-build-artifacts.rb --artifacts-only
#
# The default entrypoint runs the regression matrix; matrix child runs use
# `--artifacts-only` to prevent recursion. In CI the workflow runs the matrix
# in its own step and sets SITE_VERIFY_SELF_TESTS_HANDLED=true here, so it is
# not run twice (see the block at the end of this file).
#
# The required `site-verify / site-verify` check runs exactly this, through
# cms-platform's reusable `site-verify.yml`: it builds the site under
# JEKYLL_ENV=production and runs this file when it exists (issue #3970 — until
# this file existed the required check printed a notice and passed without
# building anything). The regression matrix in
# `scripts/test-verify-build-artifacts.rb` proves that ordinary content edits
# keep this green and that real defects turn it red.
#
# DESIGN RULE. An assertion may fail only on a genuinely broken build, never on
# a legitimate authoring choice. This check gates every PR — including the PRs
# the Decap CMS opens when the owner writes a post in the browser and the
# auto-merging platform-bump PRs — so a red result must always be one the
# reader can act on. When sensitivity and "never red on a legitimate edit"
# conflict, the narrower rule wins.
#
# * Which pages, posts and documents exist, at which URL and output file, is
#   READ FROM JEKYLL, never predicted: the script loads the site's own bundle,
#   lets Jekyll read the source tree in-process (no render, no write) and asks
#   each page/document for its `url` and `destination`. Jekyll's `exclude:`
#   prefix/glob matching, slugification, permalink styles, front matter
#   defaults, `published:`/`future:` filtering and the theme gem's hooks
#   therefore cannot disagree with what this script expects.
# * URLs are compared in one normal form: percent-decoded, NFC. The CMS keeps
#   Unicode in slugs ("Café" -> `café`) while built hrefs, canonicals and
#   sitemap entries are percent-encoded.
# * Structured formats go through a real parser: YAML for front matter and
#   the admin config, REXML for the Atom feeds and the sitemap. A file that
#   does not parse is a normal FAIL line naming the file and the parser's
#   message, never a backtrace. Tool embed ancestry uses Nokogiri's HTML5 DOM;
#   independent tag/attribute checks scan built HTML lexically (comments and
#   script/style bodies removed).
# * No assertion compares rendered text with source text: Markdown rewrites
#   text (pipes become tables, underscores become <em>, entities decode), so
#   any such comparison misfires on some legitimate post. See the Liquid
#   section for how unresolved Liquid is detected without one.
#
# THEME-GEM COUPLINGS — what a cms-platform bump can trip. Each is a property
# the gem (or a Jekyll plugin it pulls in) provides and these assertions rely
# on; a bump that changes one should change the matching assertion in the same
# PR, and that is the ONLY kind of bump this script is meant to fail:
#   1. `<title>`, `<link rel="canonical">`, `og:title` and `og:url` on every
#      rendered page come from jekyll-seo-tag via the gem's default layout
#      (`{% seo %}`); `canonical_url:` front matter replaces the canonical.
#   2. Test fixtures: mirrored from the gem's
#      `theme/lib/cms-platform-theme/exclude_e2e_posts.rb` (in
#      Adam-S-Daniel/cms-platform). Its `:posts, :post_init` hook runs BEFORE
#      Jekyll reads a post's front matter, so in practice only the FILE NAME
#      (minus the date) starting with `e2e-` (case-sensitive) — or a
#      `_config.yml` default — makes a fixture; `test_fixture: true` or
#      `slug: e2e-…` in front matter does not. Keep `fixture_post?` in step
#      with that file.
#   3. Atom feeds: `/feed.xml` (site template, rel=self link,
#      `feed.posts_limit`), per-tag `/tags/<slug>/feed.xml` from the gem's
#      tag_feeds.rb.
#   4. `/sitemap.xml` from jekyll-sitemap (urlset namespace, `sitemap: false`
#      exclusion; it does NOT exclude noindex pages and nothing here expects
#      it to).
#   5. The Decap admin: `_site/admin/index.html` and `_site/admin/config.yml`
#      are rendered by the gem's post_write hook. Only a `backend` mapping
#      that mentions THIS repository (and the OAuth base URL, when
#      `_config.yml` sets one), `site_url` when present, and a collection that
#      edits `_posts` are asserted; key names inside `backend` are not.
#   6. `/tags/<slug>/` archives and the `/tags/` index come from the gem's
#      auto_tag_pages.rb; only their canonical/link/Liquid checks apply.
#   7. A `<nav>` landmark on the home page (the gem's `_includes/header.html`:
#      Blog plus `_config.yml` `cms.nav_links`; the check accepts any `<nav>`
#      and any attribute quoting).
#   8. The `canary` layout + `_config.yml` defaults make `/e2e/*` pages
#      noindex (site-owned config, gem-owned layout).
#   9. The gem's `post` layout wraps the post body in `<div class="post-content">`
#      (asserted non-empty only for posts on that layout whose body is plain
#      prose, see "post bodies").
#  10. The home page's JSON-LD `sameAs` list comes from jekyll-seo-tag reading
#      `_config.yml` `social.links`; asserted only when that list is non-empty.
#
# Output: one `ok`/`FAIL` line per assertion, then a count. Exit 1 on any
# FAIL. `scripts/` is excluded from the Jekyll build, so this is never
# published.

require "yaml"
require "date"
require "time"
require "open3"
require "pathname"
require "rexml/document"

Encoding.default_external = Encoding::UTF_8
# Flush every line as it is printed: a crash must never leave the last visible
# line a section header.
$stdout.sync = true
$stderr.sync = true

ROOT = File.expand_path("..", __dir__).dup.force_encoding(Encoding::UTF_8)
SITE = File.join(ROOT, "_site")

$failures = []
$checks = 0

# Run one assertion. `fail_msg` (a String, or a Proc evaluated only on failure
# so it can describe what the block found) says what is wrong, where, and what
# to do; it defaults to the description. A parser error or any other exception
# in the block is a normal FAIL naming the cause — never a backtrace.
def check(desc, fail_msg = nil)
  $checks += 1
  cause = nil
  ok = begin
    yield
  rescue StandardError => e
    cause = e.message.lines.first.to_s.strip
    cause = "#{e.class}: #{cause}" unless e.is_a?(CheckError)
    false
  end
  if ok
    puts "  ok   #{desc}"
  else
    msg = begin
      fail_msg.respond_to?(:call) ? fail_msg.call : (fail_msg || desc)
    rescue StandardError
      desc
    end
    msg = "#{msg} [#{cause}]" if cause
    puts "  FAIL #{msg}"
    $failures << msg
  end
  ok
end

$warnings = []
# Run one independent unit of work (usually one file). An unexpected exception
# in the VERIFIER'S OWN processing of content becomes a visible WARN line for
# that unit, never a crash and never a FAIL: it is a limitation of this
# script, not a defect in the site. Defects in the build output are reported
# by `check`, whose own rescue turns them into FAILs.
def guard(what)
  yield
rescue StandardError => e
  msg = "#{what}: the verifier could not process this (#{e.class}: " \
        "#{e.message.lines.first.to_s.strip}); its checks were skipped"
  puts "  WARN #{msg}"
  $warnings << msg
  nil
end

# Raised for conditions whose message is already plain English.
class CheckError < StandardError; end

def section(title)
  puts
  puts "== #{title} =="
end

def u8(str)
  str.to_s.dup.force_encoding(Encoding::UTF_8).scrub
end

def rel_path(path)
  u8(path).delete_prefix("#{ROOT}/")
end

def glob(pattern)
  Dir.glob(pattern).map { |f| u8(f) }.sort
end

# Pin reads to UTF-8 so the ambient locale (often unset/"C" in CI shells,
# which Ruby reads as US-ASCII) cannot break decoding on the first em dash,
# drop a BOM, and scrub invalid bytes so a stray one cannot crash a regex scan.
def read(path)
  return nil unless File.file?(path)

  File.binread(path).force_encoding(Encoding::UTF_8).scrub.delete_prefix("﻿")
end

def yaml_load(text, file = "YAML")
  YAML.safe_load(text, permitted_classes: [Date, Time, Symbol], aliases: true)
rescue Psych::Exception => e
  raise CheckError, "#{file} is not valid YAML: #{e.message.lines.first.to_s.strip}"
end

# Jekyll's own front matter pattern (Document::YAML_FRONT_MATTER_REGEXP).
FRONT_MATTER = /\A---\s*\n(.*?\n?)^(?:---|\.\.\.)\s*$\n?/m.freeze

# [front matter text, body] of a source file ("" front matter when none).
def split_front_matter(text)
  m = text.to_s.match(FRONT_MATTER)
  m ? [m[1], m.post_match] : ["", text.to_s]
end

# Jekyll silently ignores a front matter it cannot parse (the page loses its
# title and settings), so a source file whose `---` block is not valid YAML is
# reported once as a normal FAIL.
def check_front_matter(path)
  front, = split_front_matter(read(path))
  return if front.empty?

  YAML.safe_load(front, permitted_classes: [Date, Time, Symbol], aliases: true)
rescue Psych::SyntaxError => e
  # Only a syntax error is reported. Anything else (a disallowed class or tag,
  # `!!binary`, an alias limit) is a difference between this loader and
  # Jekyll's, and the build may well succeed, so it is not asserted.
  check("BAD FRONT MATTER: #{rel_path(path)} is not valid YAML: " \
        "#{e.message.lines.first.to_s.strip} — fix the `---` block at the top of the file " \
        "(Jekyll ignores a front matter it cannot read, so the page loses its title and settings)") { false }
rescue StandardError
  nil
end

def noindex_value?(value)
  value.to_s.downcase.include?("noindex")
end

# The gem's exclude_e2e_posts.rb strips exactly this prefix before applying
# its case-sensitive `e2e-` rule.
GEM_DATE_PREFIX = /\A\d{4}-\d{2}-\d{2}-/.freeze

# Mirrors cms-platform's theme/lib/cms-platform-theme/exclude_e2e_posts.rb as
# it actually behaves: its hook fires on `:posts, :post_init`, before the
# post's front matter is read, so `data` there holds only `_config.yml`
# defaults. A post is a fixture when a default sets `test_fixture: true`, or
# the default `slug:` (else the file name minus its date) starts with `e2e-`.
def fixture_post?(doc)
  default = ->(key) { doc.site.frontmatter_defaults.find(doc.relative_path, :posts, key) }
  return true if default.call("test_fixture") == true

  explicit = default.call("slug")
  raw = if explicit.is_a?(String) && !explicit.strip.empty?
          explicit.strip
        else
          File.basename(doc.relative_path, File.extname(doc.relative_path)).sub(GEM_DATE_PREFIX, "")
        end
  raw.start_with?("e2e-")
end

# Percent-decode (UTF-8) and NFC-normalize. Every URL comparison goes through
# this so `/blog/café/` and `/blog/caf%C3%A9/` are the same URL.
def percent_decode(text)
  bytes = text.to_s.b.gsub(/%\h\h/n) { |m| m[1, 2].hex.chr }
  bytes.force_encoding(Encoding::UTF_8).scrub
end

def norm(url)
  percent_decode(url).unicode_normalize(:nfc)
end

# Flat CSS rules from a <style> block: [[media-prelude or nil, selector, {prop => value}]].
# A small brace-aware tokenizer, so a check can ask "is this rule INSIDE that @media block"
# instead of matching text that happens to sit nearby (comments are dropped first).
def css_rules(text)
  css = text.gsub(%r{/\*.*?\*/}m, "")
  rules = []
  media = nil
  depth = 0
  buf = +""
  css.each_char do |ch|
    case ch
    when "{"
      head = buf.strip
      buf = +""
      if head.start_with?("@media")
        media = head
        depth = 1
      else
        rules << [media, head.gsub(/\s+/, " "), nil]
      end
    when "}"
      if rules.last && rules.last[2].nil?
        decls = buf.split(";").map { |d| d.split(":", 2).map(&:strip) }.select { |d| d.size == 2 }
        rules.last[2] = decls.to_h { |k, v| [k.downcase, v] }
      elsif depth == 1
        media = nil
        depth = 0
      end
      buf = +""
    else
      buf << ch
    end
  end
  rules.select { |r| r[2] }
end

ENTITY_NAMES = { "amp" => "&", "lt" => "<", "gt" => ">", "quot" => '"', "apos" => "'",
                 "nbsp" => " " }.freeze

def html_unescape(text)
  text.to_s.gsub(/&(?:#(\d+)|#[xX](\h+)|(\w+));/) do |whole|
    if Regexp.last_match(1) || Regexp.last_match(2)
      code = Regexp.last_match(1)&.to_i || Regexp.last_match(2).hex
      begin
        [code].pack("U")
      rescue RangeError
        whole
      end
    else
      ENTITY_NAMES.fetch(Regexp.last_match(3), whole)
    end
  end
end

# Map a root-relative URL path to the file in `_site` that serves it, or nil.
# `/x/` serves `x/index.html`; `/x` serves the file `x`, `x/index.html`, or
# (Jekyll writes extension-less permalinks that way) `x.html`. Both NFC and NFD
# spellings of the path are tried because the file system keeps whatever the
# source file name used.
def built_file(url_path)
  decoded = norm(url_path.to_s.sub(/[?#].*\z/m, ""))
  return nil unless decoded.start_with?("/")

  [decoded, decoded.unicode_normalize(:nfd)].uniq.each do |path|
    local = File.expand_path(File.join(SITE, path))
    next unless local == SITE || local.start_with?("#{SITE}/")

    index = File.join(local, "index.html")
    candidates = if path.end_with?("/")
                   [index]
                 else
                   [local, index] + (File.extname(local).empty? ? ["#{local}.html"] : [])
                 end
    found = candidates.find { |c| File.file?(c) }
    return found if found
  end
  nil
end

# The URL path a built HTML file is served at (inverse of built_file).
def url_path_of(file)
  rel = u8(file).delete_prefix(SITE)
  File.basename(rel) == "index.html" ? rel.delete_suffix("index.html") : rel
end

# Built HTML with the parts that must never be mistaken for markup removed:
# comments, and the bodies of <script>/<style>.
def clean_html(html)
  html.to_s.gsub(/<!--.*?-->/m, "")
      .gsub(%r{(<(script|style)\b[^>]*>).*?(</\2\s*>)}mi, '\1\3')
end

TAG_ATTRS = /((?:[^>"']|"[^"]*"|'[^']*')*)/.freeze
ATTR_PAIR = /([^\s"'<>\/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?/.freeze

# Lexical tag scan: every start tag named `name`, as an attribute Hash with
# entity-decoded values. Handles double-quoted, single-quoted and unquoted
# attribute values and `>` inside a quoted value.
def tags(html, name)
  clean_html(html).scan(/<#{name}\b#{TAG_ATTRS}>/im).map do |(attrs)|
    attrs.scan(ATTR_PAIR).to_h do |k, v1, v2, v3|
      [k.downcase, html_unescape(v1 || v2 || v3 || "")]
    end
  end
end

# Lexical declarations for the site's known inline tool-layout contract, not a
# CSS evaluator: these values contain no strings or nested declaration blocks.
# Repeated properties follow CSS priority: important beats normal, and the last
# declaration wins within the same priority. Whitespace runs normalize.
# For the stage and iframe in this site's horizontal layout, logical inline-size
# and physical width compete for the same width before resolving that priority.
def inline_declarations(style)
  source = style.to_s
  # The lexical scan below cannot safely interpret syntax that can mask a
  # declaration boundary or priority suffix, so reject it for this contract.
  return {} if source.match?(%r{/\*|[\\{}"']})

  priorities = {}
  source.split(";").each_with_object({}) do |declaration, values|
    name, value = declaration.split(":", 2)
    name = name.to_s.strip.downcase
    name = "width" if name == "inline-size"
    value = value.to_s.split.join(" ")
    important = !!value.sub!(/\s*!\s*important\z/i, "")
    next if priorities[name] && !important

    values[name] = value
    priorities[name] = important
  end
end

def noindex?(html)
  tags(html, "meta").any? do |m|
    m["name"].to_s.downcase == "robots" && noindex_value?(m["content"])
  end
end

# The inner HTML of the first `<div>` whose class list contains `klass`
# (nested divs balanced), or nil when there is no such div.
def div_inner(html, klass)
  open = html.match(/<div\b[^>]*\bclass\s*=\s*["'](?:[^"']*\s)?#{Regexp.escape(klass)}(?:\s[^"']*)?["'][^>]*>/i)
  return nil unless open

  depth = 1
  pos = open.end(0)
  while (m = html.match(%r{<(/?)div\b[^>]*>}i, pos))
    depth += m[1].empty? ? 1 : -1
    return html[open.end(0)...m.begin(0)] if depth.zero?

    pos = m.end(0)
  end
  nil
end

def element_names(list)
  list.is_a?(Array) ? list.map { |c| c.is_a?(Hash) ? c["name"] : nil }.compact : []
end

def parse_xml(path)
  text = read(path)
  raise CheckError, "#{rel_path(path)} was not built" if text.nil?

  REXML::Document.new(text)
rescue REXML::ParseException => e
  raise CheckError, "#{rel_path(path)} is not well-formed XML: #{e.message.lines.first.to_s.strip}"
end

# Any brace, in any spelling an author could use to show one: a literal brace,
# or its HTML entity.
BRACE_MARKER = /[{}]|&#0*12[35];|&#x0*7[bd];|&[lr]brace;|&[lr]cub;/i.freeze
BRACE_ENTITY = /&#0*12[35];|&#x0*7[bd];|&[lr]brace;|&[lr]cub;/i.freeze

# Does a Liquid TEMPLATE source contain a brace that can survive rendering?
# Liquid consumes its own `{{ … }}`/`{% … %}` tags, so those alone do not
# count; anything else that could put a brace in the output does: braces in
# front matter (titles etc. are printed), a `{% raw %}` block, a brace entity,
# a tag whose inner text holds a brace (`{{ '{{' }}`), or a stray brace left
# once the tags are removed. A source that opts out of Liquid counts any brace.
def template_brace?(front, body, data)
  return true if front.match?(BRACE_MARKER)
  return body.match?(BRACE_MARKER) if data["render_with_liquid"] == false
  return true if body.match?(BRACE_ENTITY) || body.match?(/\{%-?\s*raw\b/)

  rest = body.gsub(/\{\{.*?\}\}|\{%.*?%\}/m) { |tag| tag[2..-3].match?(/[{}]/) ? "{" : "" }
  rest.match?(/[{}]/)
end

def liquid_template?(body)
  body.match?(/\{\{|\{%/)
end

# [front matter text, body] of a model entry, the body being the `content`
# Jekyll itself split off (it accepts `...` as a closing line, among others).
# When the body is not a suffix of the file, the whole file counts as front
# matter, which only ever widens what is treated as authored braces.
def entry_parts(entry)
  text = read(entry[:file]).to_s
  body = entry[:body].to_s
  [text.end_with?(body) ? text.delete_suffix(body) : text, body]
end

# --------------------------------------------------------------------------
# Jekyll's own model of the site, read in-process from the same bundle the
# build used. Nothing is rendered or written; `read` runs the reader and the
# theme gem's read-time hooks, which is all that decides what exists where.
module SiteModel
  module_function

  def load(root, dest)
    ENV["JEKYLL_ENV"] ||= "production"
    gemfile = ENV["BUNDLE_GEMFILE"].to_s.empty? ? File.join(root, "Gemfile") : ENV["BUNDLE_GEMFILE"]
    if File.file?(gemfile)
      ENV["BUNDLE_GEMFILE"] = gemfile
      require "bundler/setup"
    end
    require "jekyll"
    Jekyll.logger.log_level = :error
    Jekyll::PluginManager.require_from_bundler
    # `disable_disk_cache` keeps this read from writing `.jekyll-cache/`; it
    # does not change what is read.
    base = Jekyll.configuration("source" => root, "destination" => dest, "quiet" => true,
                                "disable_disk_cache" => true)
    # The second read admits unpublished and future posts, so a post it lacks
    # was never read at all.
    [read_site(base), read_site(base.merge("unpublished" => true, "future" => true))]
  end

  def read_site(config)
    site = Jekyll::Site.new(config)
    site.reset
    site.read
    site
  end

  # Every page and written collection document as a plain Hash.
  def entries(site, dest)
    pages = site.pages.map do |p|
      { kind: :page, src: u8(p.relative_path), data: p.data, url: u8(p.url),
        dest: u8(p.destination(dest)), file: File.join(site.source, p.relative_path), doc: nil,
        body: u8(p.content) }
    end
    docs = site.collections.values.select(&:write?).flat_map do |c|
      c.docs.map do |d|
        { kind: c.label.to_sym, src: u8(d.relative_path), data: d.data, url: u8(d.url),
          dest: u8(d.destination(dest)), file: d.path, doc: d, body: u8(d.content) }
      end
    end
    pages + docs
  end
end

# --------------------------------------------------------------------------
begin
config = begin
  yaml_load(read(File.join(ROOT, "_config.yml")).to_s, "_config.yml") || {}
rescue CheckError => e
  puts "  FAIL #{e.message}"
  puts
  puts "1 assertion(s) FAILED — _config.yml must parse before anything else can be verified."
  exit 1
end
config = {} unless config.is_a?(Hash)
SITE_URL = "#{config['url']}#{config['baseurl']}".chomp("/")
FUTURE_POSTS = config["future"] == true

# Absolute same-site URL -> root-relative path; anything else unchanged.
def site_path(ref)
  return "/" if ref == SITE_URL
  return ref.delete_prefix(SITE_URL) if ref.start_with?("#{SITE_URL}/")

  ref
end

section "the build exists"
unless check("_site/ exists",
             "MISSING BUILD: there is no _site/ to verify — run `bundle exec jekyll build` first") do
  File.directory?(SITE)
end
  puts
  puts "1 assertion(s) FAILED — there is no _site/ to verify."
  exit 1
end
check("_config.yml has a site url to build canonical links from (#{SITE_URL.inspect})",
      "CONFIG: _config.yml `url:` is #{config['url'].inspect}; canonical links need an absolute " \
      "http(s) URL (e.g. https://adamdaniel.ai)") { SITE_URL.match?(%r{\Ahttps?://}) }
%w[index.html 404.html robots.txt feed.xml sitemap.xml].each do |name|
  check("_site/#{name} was built",
        "MISSING FILE: _site/#{name} was not built — check the Jekyll build log and that the " \
        "plugin/layout that produces it is still enabled") { File.file?(File.join(SITE, name)) }
end

glob(File.join(ROOT, "{_posts,_tools,_tags,_e2e,_projects,pages}", "**", "*.{md,markdown,html}"))
  .each { |f| guard(rel_path(f)) { check_front_matter(f) } }

model = published_site = all_site = nil
check("Jekyll's model of the source tree loads from this site's bundle",
      "VERIFIER ENVIRONMENT: could not load Jekyll in-process from this site's Gemfile — run the " \
      "verifier from the repository root after `bundle install` (this is an environment " \
      "problem, not a content problem)") do
  published_site, all_site = SiteModel.load(ROOT, SITE)
  model = SiteModel.entries(published_site, SITE)
  true
end
model ||= []
now = Time.now
# A document Jekyll only builds when `future: true` and whose date is in (or
# within a day of) the future is not asserted either way: the build and this
# read ran at different moments.
deferred = lambda do |entry|
  doc = entry[:doc]
  !FUTURE_POSTS && doc && doc.data["date"] && doc.date > now - 86_400
end

# Built file -> every source entry Jekyll writes there. More than one claimant
# is a URL conflict Jekyll resolves by writing twice; such a file keeps only
# its existence check, since which source "won" is not ours to predict.
CLAIMS = Hash.new { |h, k| h[k] = [] }
model.each { |e| CLAIMS[e[:dest]] << e }
def claimants(file)
  CLAIMS.fetch(u8(file), [])
end

def source_note(file)
  list = claimants(file)
  list.empty? ? "" : " (source: #{list.map { |e| e[:src] }.join(', ')})"
end

static_dests = published_site ? published_site.static_files.map { |s| u8(s.destination(SITE)) } : []

# Pages this site renders itself. `admin/` is gem-delivered Decap machinery,
# `assets/` holds vendored standalone apps (their own <head>), and a static
# file Jekyll copied verbatim was never rendered; none of those carry the site
# chrome these assertions are about.
site_pages = glob(File.join(SITE, "**", "*.html")).reject do |f|
  rel = f.delete_prefix("#{SITE}/")
  rel.start_with?("admin/", "assets/") || static_dests.include?(f)
end
check("the build rendered site pages to check (#{site_pages.size} found)",
      "MISSING PAGES: _site has no rendered HTML pages — the build produced nothing to verify") do
  !site_pages.empty?
end

# --------------------------------------------------------------------------
section "every page and document Jekyll reads is built; unpublished ones are not"
check("Jekyll reads a home page at /",
      "MISSING SOURCE: Jekyll reads no page at / — index.html (the home page) is missing or excluded") do
  model.any? { |e| e[:kind] == :page && e[:url] == "/" }
end
model.each do |entry|
  guard(entry[:src]) do
    next if deferred.call(entry)

    noun = entry[:kind] == :page ? "PAGE" : entry[:kind].to_s.upcase.sub(/S\z/, "")
    check("#{entry[:src]} is built at #{entry[:url]}",
          "MISSING #{noun}: #{entry[:src]} is published but its output #{rel_path(entry[:dest])} " \
          "(#{entry[:url]}) is not in _site — check the build log") { File.file?(entry[:dest]) }
  end
end
if all_site
  published_srcs = model.map { |e| e[:src] }
  owned = CLAIMS.keys + static_dests
  (guard("unpublished documents") { SiteModel.entries(all_site, SITE) } || []).each do |entry|
    guard(entry[:src]) do
      next if published_srcs.include?(entry[:src]) || deferred.call(entry)
      next if owned.include?(entry[:dest]) # another source (or a static file) writes this file
      # Generator output Jekyll never "reads": an unpublished document pointed at
      # one of these URLs is not something this script can attribute.
      next if rel_path(entry[:dest]).match?(%r{\A_site/(admin|tags)/|\A_site/(feed|sitemap)\.xml\z|\A_site/robots\.txt\z})

      check("#{entry[:src]} is `published: false` and is NOT built at #{entry[:url]}",
            "UNPUBLISHED BUT BUILT: #{entry[:src]} is `published: false` yet #{rel_path(entry[:dest])} " \
            "exists — something other than this file is producing it") { !File.exist?(entry[:dest]) }
    end
  end
end

# Posts that silently vanish because of configuration (`exclude:` covering
# `_posts`, a collections change) are real breakage, but an owner with no
# publishable posts is not. Jekyll's own reader, with unpublished and future
# posts admitted, tells the two apart: post-named files on disk (Jekyll's own
# DATE_FILENAME_MATCHER, minus the entries its EntryFilter always skips) but
# zero posts read means the files were never read at all.
if all_site
  guard("_posts/") do
    filter = Jekyll::EntryFilter.new(all_site)
    posts_dir = File.join(ROOT, "_posts")
    on_disk = glob(File.join(posts_dir, "**", "*")).select do |f|
      rel = f.delete_prefix("#{posts_dir}/")
      File.file?(f) && Jekyll::Document::DATE_FILENAME_MATCHER.match?(rel) &&
        rel.split("/").none? { |part| filter.special?(part) || filter.backup?(part) }
    end
    read_count = all_site.posts.docs.size
    check("Jekyll reads the post files in _posts/ (#{on_disk.size} on disk, #{read_count} read, " \
          "published or not)",
          "POSTS NOT READ: _posts/ holds #{on_disk.size} post file(s) but Jekyll read none of them, " \
          "published or not — every post has vanished from the site. Check `exclude`, `include` " \
          "and `collections` in _config.yml") { on_disk.empty? || read_count.positive? }
  end
end

posts = model.select { |e| e[:kind] == :posts }
fixture_posts = posts.select { |p| fixture_post?(p[:doc]) }
public_posts = posts.reject { |p| fixture_posts.include?(p) || deferred.call(p) }
puts "  (#{posts.size} published posts: #{public_posts.size} public, #{fixture_posts.size} test fixtures)"

# --------------------------------------------------------------------------
section "navigation: every main-nav link leads to a built page"
home_html = read(File.join(SITE, "index.html")).to_s
nav_blocks = clean_html(home_html).scan(%r{<nav\b[^>]*>.*?</nav>}mi)
check("home page has a navigation landmark (<nav>)",
      "NAV: the home page has no <nav> element — the site header/navigation did not render " \
      "(check `cms.nav_links` in _config.yml, any _includes/header.html override and the layout)") { !nav_blocks.empty? }
nav_links = nav_blocks.flat_map { |b| tags(b, "a").map { |a| a["href"].to_s.strip } }.reject(&:empty?).uniq
check("the navigation has links (#{nav_links.size})",
      "NAV: the home page <nav> has no links") { !nav_links.empty? }
nav_links.each do |href|
  next if href.start_with?("#", "?") || href.match?(/\A[a-z][a-z0-9+.-]*:/i) && !href.start_with?("#{SITE_URL}/")

  path = site_path(href)
  next unless path.start_with?("/")

  check("nav link #{href} resolves to a built page",
        "NAV LINK: #{href} in the main navigation is not built — fix the link in " \
        "`cms.nav_links` in _config.yml or restore/publish the page it points to") { !built_file(path).nil? }
end

# The main nav marks the current section for assistive technology (#4127, the
# theme header's contract from cms-platform#737): the link to a section index
# (/blog/, /tools/, /about/) carries aria-current="page" on that index and
# aria-current="true" on a page under it, matched on whole URL segments, and
# keeps class="active" on both. Blog also counts /tags/ as its section
# (cms-platform#757). The header is the gem's; Tools and About come from
# `cms.nav_links` in _config.yml. A page with no such link in its nav (a
# standalone layout) says nothing about it and is skipped.
NAV_SECTIONS = %w[/blog/ /tools/ /about/].freeze
NAV_ALSO_UNDER = { "/blog/" => %w[/tags/] }.freeze
nav_current = lambda do |href, path|
  if path == href then "page"
  elsif ([href] + NAV_ALSO_UNDER.fetch(href, [])).any? { |under| path.start_with?(under) } then "true"
  end
end
NAV_SECTIONS.each do |section_href|
  guard("nav aria-current #{section_href}") do
    wrong = []
    seen = 0
    site_pages.each do |file|
      nav = clean_html(read(file).to_s).scan(%r{<nav\b[^>]*>.*?</nav>}mi).join
      # A link that lost its trailing slash still serves the section index, but
      # the header then matches only its exact page: find it and judge it.
      link = tags(nav, "a").find { |a| norm(site_path(a["href"].to_s.strip)).sub(%r{/?\z}, "/") == section_href }
      next unless link

      seen += 1
      path = norm(url_path_of(file))
      want = nav_current.call(section_href, path)
      got = link["aria-current"]
      active = link["class"].to_s.split.include?("active")
      next if got == want && active == !want.nil?

      # The section index goes first: it is the page the message must name, and
      # a post slug sorting before "index" would otherwise push it past the
      # three listed (#4608).
      wrong.public_send(path == section_href ? :unshift : :push,
                        "#{path} has aria-current=#{got.inspect} class=#{link['class'].inspect} " \
                        "(expected #{want.inspect}, #{want ? 'with' : 'without'} class \"active\")")
    end
    next if seen.zero? # the owner removed this link from every page: nothing to mark

    check("the #{section_href} nav link marks the current section on #{seen} pages",
          "NAV CURRENT: the #{section_href} link in the main navigation has the wrong " \
          "aria-current/active state on #{wrong.size} page(s): #{wrong.first(3).join('; ')} — " \
          "the header must emit aria-current=\"page\" on #{section_href} and " \
          "aria-current=\"true\" under it (whole-segment match), as the theme header does " \
          "for a `cms.nav_links` url with a trailing slash") do
      wrong.empty?
    end
  end
end

# --------------------------------------------------------------------------
section "favicon: the site's own AD icon set is built and linked from every page"
# The theme's placeholder favicon.svg is what this site served until the AD mark
# shadowed it; favicon.ico and apple-touch-icon.png used to 404. The <link>s are
# the theme's favicon.html (v0.1.197+), which links /favicon.ico and
# /apple-touch-icon.png because the site ships both at its root.

# PNG width/height from the IHDR chunk; nil when the bytes are not a PNG.
def png_size(bytes)
  return nil unless bytes && bytes.byteslice(0, 8) == "\x89PNG\r\n\x1a\n".b && bytes.byteslice(12, 4) == "IHDR"

  bytes.byteslice(16, 8).unpack("NN")
end

def site_bytes(rel)
  path = File.join(SITE, rel)
  File.file?(path) ? File.binread(path) : nil
end

check("/apple-touch-icon.png is a 180x180 PNG",
      "FAVICON: _site/apple-touch-icon.png is missing or not a 180x180 PNG — rerun " \
      "`node scripts/render-icons.mjs` and commit the result") { png_size(site_bytes("apple-touch-icon.png")) == [180, 180] }
ico = site_bytes("favicon.ico")
ico_count = ico && ico.bytesize >= 6 && ico.unpack("vv") == [0, 1] ? ico.unpack("vvv")[2] : 0
ico_sizes = (0...ico_count).map do |i|
  w, h, _c, _r, _planes, _bpp, len, off = ico.byteslice(6 + 16 * i, 16).to_s.unpack("CCCCvvVV")
  w && png_size(ico.byteslice(off, len)) == [w, h] ? w : nil
end
check("/favicon.ico is an ICO of PNG images that includes 16 and 32 px (got #{ico_sizes.inspect})",
      "FAVICON: _site/favicon.ico is missing or is not an ICO of PNG images with 16 and 32 px " \
      "entries — rerun `node scripts/render-icons.mjs` and commit the result") do
  ico_sizes.all? && ([16, 32] - ico_sizes).empty?
end
favicon_svg = read(File.join(SITE, "assets", "favicon.svg")).to_s
check("/assets/favicon.svg is the AD monogram in the site's palette, not the theme placeholder",
      "FAVICON: _site/assets/favicon.svg is not the site's AD monogram (aria-label=\"AD\", " \
      "#285aff, #d8e4ff) — assets/favicon.svg must shadow the cms-platform theme's placeholder") do
  favicon_svg.include?('aria-label="AD"') && favicon_svg.include?("#285aff") && favicon_svg.include?("#d8e4ff")
end
check("/assets/favicon.svg is well-formed XML (browsers refuse to draw a malformed SVG icon)",
      "FAVICON: _site/assets/favicon.svg is not well-formed XML — a browser will not decode it as a tab " \
      "icon (a `--` inside an XML comment is the usual cause)") do
  doc = REXML::Document.new(favicon_svg)
  !doc.root.nil? && doc.root.name == "svg"
end

# The AD monogram, option #13: near-black tile, cobalt glow, pale-blue letters
# outlined as one path. Parsed with REXML, never a regex scan.
svg_root = begin
  REXML::Document.new(favicon_svg).root
rescue REXML::ParseException
  nil
end
svg_els = ->(name) { svg_root ? REXML::XPath.match(svg_root, ".//*[local-name()='#{name}']") : [] }
svg_attrs = ->(el, *names) { names.map { |n| el.attributes[n] } }
check("/assets/favicon.svg is a 64x64 icon labeled AD",
      "FAVICON SVG: _site/assets/favicon.svg must have viewBox=\"0 0 64 64\" and aria-label=\"AD\"") do
  svg_root && svg_attrs.call(svg_root, "viewBox", "aria-label") == ["0 0 64 64", "AD"]
end
check("/assets/favicon.svg draws its letters as one filled outline path, not <text>",
      "FAVICON SVG: _site/assets/favicon.svg must draw the letters as one filled #d8e4ff <path> " \
      "with no stroke and no <text> (a browser tab has no Fira Code to draw text with)") do
  paths = svg_els.call("path")
  svg_els.call("text").empty? && paths.size == 1 && paths[0].attributes["fill"] == "#d8e4ff" &&
    paths[0].attributes["d"].to_s.length > 100 && paths[0].attributes["stroke"].nil?
end
check("/assets/favicon.svg is a near-black rounded tile with a cobalt glow overlay",
      "FAVICON SVG: _site/assets/favicon.svg must be a 64x64 rx=14 #04060f tile under a url(#glow) " \
      "overlay, with one radialGradient#glow (50% 55% 60%) from #285aff at 0.55 to 0") do
  tile, glow = svg_els.call("rect")
  grads = svg_els.call("radialGradient")
  stops = grads.size == 1 ? REXML::XPath.match(grads[0], "*[local-name()='stop']") : []
  svg_els.call("rect").size == 2 &&
    svg_attrs.call(tile, "width", "height", "rx", "fill") == %w[64 64 14 #04060f] &&
    svg_attrs.call(glow, "width", "height", "rx", "fill") == ["64", "64", "14", "url(#glow)"] &&
    grads.size == 1 && grads[0].attributes["id"] == "glow" &&
    svg_attrs.call(grads[0], "cx", "cy", "r") == %w[50% 55% 60%] &&
    stops.map { |st| svg_attrs.call(st, "offset", "stop-color", "stop-opacity") } ==
      [["0", "#285aff", "0.55"], ["1", "#285aff", "0"]]
end
check("/assets/favicon.svg letters sit upright on the y=43 baseline",
      "FAVICON SVG: the A in _site/assets/favicon.svg is not upright on the y=43 baseline " \
      "(its outer outline must bottom out at 43, top out between 20 and 24, and be wider at the feet)") do
  d = svg_els.call("path").first&.attributes&.[]("d").to_s
  # The first subpath is the A's outer outline (straight segments only).
  a = d.split(/(?=M)/).first.to_s.scan(/(-?\d+(?:\.\d+)?) (-?\d+(?:\.\d+)?)/).map { |x, y| [x.to_f, y.to_f] }
  ys = a.map(&:last)
  span = ->(y) { xs = a.select { |_, v| v == y }.map(&:first); xs.max - xs.min }
  !a.empty? && ys.max.round(2) == 43.0 && ys.min.between?(20.0, 24.0) && span.call(ys.min) < span.call(ys.max)
end
favicon_url = config.dig("cms", "favicon_url") if config["cms"].is_a?(Hash)
[["/", "index.html"], ["/404.html", "404.html"]].each do |label, rel|
  links = tags(read(File.join(SITE, rel)).to_s, "link")
  icons = links.select { |l| l["rel"].to_s.split.include?("icon") }.map { |l| l["href"] }
  check("#{label} <head> links the Apple touch icon",
        "FAVICON LINK: _site/#{rel} has no <link rel=\"apple-touch-icon\" href=\"/apple-touch-icon.png\"> — " \
        "the theme's favicon.html links it only while /apple-touch-icon.png is at the site root") do
    links.any? { |l| l["rel"] == "apple-touch-icon" && l["href"] == "/apple-touch-icon.png" }
  end
  if favicon_url.to_s.empty?
    check("#{label} <head> links favicon.ico, then the SVG icon",
          "FAVICON LINK: _site/#{rel} must link /favicon.ico, then /assets/favicon.svg, as its " \
          "rel=icon links (found #{icons.inspect}) — the theme's favicon.html links the .ico only " \
          "while /favicon.ico is at the site root") do
      icons == ["/favicon.ico", "/assets/favicon.svg"]
    end
  else
    check("#{label} <head> links cms.favicon_url as its icon",
          "FAVICON LINK: _config.yml sets cms.favicon_url but _site/#{rel} links #{icons.inspect}") do
      icons == [favicon_url]
    end
  end
end

# --------------------------------------------------------------------------
section "tools: every tool states its Hidden switch"
# Every tool states `published`, the key under the Hidden switch. The platform's
# `hidden-switch` widget reads a missing key as shown, but the plain boolean this
# collection used before cms-platform v0.1.213 read it as off and hid the tool on
# its next save, and an explicit key is what Jekyll reads.
glob(File.join(ROOT, "_tools", "*.md")).each do |f|
  guard(rel_path(f)) do
    front, = split_front_matter(read(f))
    value = (yaml_load(front, rel_path(f)) || {})["published"]
    check("#{rel_path(f)} states published: true or false",
          "HIDDEN SWITCH: #{rel_path(f)} has no `published: true` or `published: false` in its front " \
          "matter; every tool states the key the Hidden switch writes") do
      [true, false].include?(value)
    end
  end
end

# --------------------------------------------------------------------------
section "tools: every tool is listed and embeds a vendored app that exists"
tools_index = read(File.join(SITE, "tools", "index.html")).to_s
tools_index_links = tags(tools_index, "a").map { |a| norm(site_path(a["href"].to_s)) }
# Targets already reported by a more specific assertion; the generic link scan
# below does not repeat them.
reported_missing = []
model.select { |e| e[:kind] == :tools }.each do |tool|
  guard(tool[:src]) do
    url = tool[:url]
    rel = tool[:src]
    check("/tools/ lists #{url}",
          "TOOLS LIST: /tools/ does not link to #{url} (#{rel}) — check tools/index.html and " \
          "the tool's front matter") { tools_index_links.include?(norm(url)) }
    embed = tool[:data]["embed_src"].to_s.strip
    # The tool layout prints it through `relative_url`, which roots a relative path.
    embed = "/#{embed}" unless embed.empty? || embed.start_with?("/") || embed.match?(%r{\A([a-z][a-z0-9+.-]*:|//)}i)
    next if embed.empty? || !File.file?(tool[:dest]) || claimants(tool[:dest]).size > 1

    html = read(tool[:dest])
    dom = nil
    iframes = []
    check("#{url} embeds #{embed} in an iframe",
          "TOOL EMBED: #{url} (#{rel}) does not render an <iframe> for embed_src #{embed} — " \
          "check _layouts/tool.html") do
      require "nokogiri"
      dom = Nokogiri::HTML5.parse(html, parse_noscript_content_as_text: true)
      iframes = dom.css("iframe").select do |iframe|
        norm(site_path(iframe["src"].to_s)) == norm(site_path(embed))
      end
      !iframes.empty?
    end
    next unless dom

    if tool[:data]["layout"] == "tool"
      # Guard this site's viewport-centered desktop stage (#4117), whose behavior is
      # validated in a browser. Pixel tokens alone cannot establish a CSS width:
      # min(780px, 1400px), for example, still confines the app to its phone layout.
      # Author-selected custom layouts remain free to choose their own stage.
      # A wrapper can narrow the iframe's containing block even inside the stage.
      # Arbitrary wrapper CSS cannot be established statically, so this layout's
      # contract requires every matching iframe to be a direct child of its stage.
      # An unrelated or wrong-src stage cannot stand in for its actual container.
      stages = iframes.map do |iframe|
        parent = iframe.parent
        parent if parent&.name == "div" && parent.classes.include?("tool-embed")
      end
      declarations = stages.map { |stage| inline_declarations(stage&.[]("style")) }
      contract = { "width" => "min(1400px, 100vw - 3rem)", "position" => "relative",
                   "left" => "50%", "transform" => "translateX(-50%)" }
      actual = declarations.map do |styles|
        contract.keys.map { |name| "#{name}=#{styles[name].inspect}" }.join(", ")
      end.join("; ")
      iframe_declarations = iframes.map { |iframe| inline_declarations(iframe["style"]) }
      iframe_widths = iframe_declarations.map { |styles| styles["width"] }
      # A physical or logical width cap can override the requested width. This
      # static contract permits only absent caps or explicit none, not CSS math.
      cap_properties = %w[max-width max-inline-size]
      caps = (declarations + iframe_declarations).map do |styles|
        cap_properties.to_h { |name| [name, styles[name]] }
      end
      check("#{url} preserves the viewport-centered embed stage and full-width iframe",
        "TOOL EMBED: #{url} (#{rel}) does not preserve the viewport-centered embed stage " \
        "(#{actual}; matching iframe widths=#{iframe_widths.inspect}; " \
        "stage and iframe size caps=#{caps.inspect}) — restore width: " \
        "min(1400px, 100vw - 3rem); position: relative; left: 50%; transform: translateX(-50%); " \
        "and iframe width: 100% as a direct child of div.tool-embed in _layouts/tool.html; " \
        "max-width and max-inline-size must be absent or none on both elements") do
        stages.all? &&
          declarations.all? { |styles| contract.all? { |name, value| styles[name] == value } } &&
          !iframe_widths.empty? && iframe_widths.all? { |width| width == "100%" } &&
          caps.all? { |styles| styles.values.all? { |value| value.nil? || value == "none" } }
      end
      # One scroller on a phone (UX review 21): under 700px the iframe is hidden and a
      # prominent link opens the app full screen instead. The style block is parsed into
      # rules (css_rules), so the hide must sit inside the phone @media block itself.
      phone_links = dom.css("a.tool-open-phone").select do |a|
        norm(site_path(a["href"].to_s)) == norm(site_path(embed))
      end
      rules = css_rules(dom.css("style").map(&:text).join("\n"))
      phone_hide = rules.any? do |media, selector, decls|
        media.to_s.match?(/max-width:\s*699(\.98)?px/) && selector == ".tool-embed" &&
          decls["display"] == "none"
      end &&
        rules.none? { |media, selector, decls| media.nil? && selector == ".tool-embed" && decls["display"] == "none" }
      check("#{url} swaps the iframe for an open link under 700px",
            "TOOL PHONE: #{url} (#{rel}) needs an a.tool-open-phone linking to #{embed} " \
            "(found #{phone_links.size}) and an @media (max-width: 699.98px) rule that sets " \
            ".tool-embed to display: none (found #{phone_hide}) — see _layouts/tool.html") do
        !phone_links.empty? && phone_hide
      end
      check("#{url} sizes the desktop frame to the viewport below the header",
            "TOOL FRAME: #{url} (#{rel}) has no `.tool-embed iframe` rule with " \
            "height: calc(100vh - ...) — see _layouts/tool.html") do
        rules.any? do |media, selector, decls|
          media.nil? && selector == ".tool-embed iframe" &&
            decls["height"].to_s.match?(/\Acalc\(100d?vh\s*-/)
        end
      end
      # A tool can keep its state in the address fragment and mirror it into this page's
      # address, so both Open links must carry the page's fragment when used, or a link
      # shared from a desktop opens the default state on a phone (#5921). This only
      # looks for the script's tokens; scripts/check-tool-open-links.js runs it in a browser.
      carriers = dom.css("script").map(&:text).select do |js|
        js.include?(".tool-open-phone") && js.include?(".tool-open-full") &&
          js.include?("location.hash") && %w[pointerdown focus click].all? { |t| js.include?("'#{t}'") }
      end
      check("#{url} carries the page's address fragment onto its open links",
            "TOOL LINK HASH: #{url} (#{rel}) has no inline script that copies location.hash onto " \
            "a.tool-open-phone and a.tool-open-full on pointerdown, focus and click (found " \
            "#{carriers.size}) — see _layouts/tool.html and issue #5921") { !carriers.empty? }
    end
    next if embed.match?(%r{\A([a-z][a-z0-9+.-]*:|//)}i) # external app: nothing to look up

    unless check("#{rel}'s embedded app #{embed} is in _site",
                 "TOOL EMBED: #{rel} embeds #{embed} but that app is not built — add the app under " \
                 "assets/tools/ (or fix embed_src)") { !built_file(embed).nil? }
      reported_missing << norm(embed.sub(/[?#].*\z/m, ""))
    end
  end
end
# /tools/ must sit in the same column as the header and every other page; the
# `container--wide` modifier made its heading start left of the site name (#4115).
check("/tools/ uses the standard content column (no container--wide)",
      "TOOLS LAYOUT: _site/tools/index.html has an element with class `container--wide` — the Tools " \
      "heading would not line up with the site header; use the plain `container` in tools/index.html") do
  tags(tools_index, "div").none? { |d| d["class"].to_s.split.include?("container--wide") }
end
# A tool card's title is the level under the page's <h1>: an <h3> there skips a
# level (Lighthouse heading-order, axe heading-order).
card_titles = []
check("/tools/ card titles are <h2> under the page <h1>",
      -> { "TOOLS HEADINGS: _site/tools/index.html card titles are #{card_titles.map(&:name).uniq.inspect}, " \
           "not h2 — a card title sits directly under the page <h1>; use <h2> in tools/index.html" }) do
  require "nokogiri"
  card_titles = Nokogiri::HTML5.parse(tools_index).css("article.project-card .project-card-inner > :first-child")
  card_titles.all? { |h| h.name == "h2" }
end
glob(File.join(ROOT, "_data", "tool_sources", "*.yml")).each do |src|
  guard(rel_path(src)) do
    slug = File.basename(src, ".yml")
    rel = rel_path(src)
    app = "/assets/tools/#{slug}/"
    next if reported_missing.include?(norm(app))

    check("vendored tool #{slug} (#{rel}) is built at #{app}",
          "VENDORED TOOL: #{rel} declares a vendored app but #{app} is not in _site — " \
          "re-vendor it or remove the source file") { !built_file(app).nil? }
  end
end

# --------------------------------------------------------------------------
section "landmarks: every site page has at most one <main>"
# The layout wraps each page in `<main id="main-content">`; a page body that
# opens its own `<main>` nests a second landmark inside it (the home page did).
# Counts start tags with the same tokenizer as the other HTML checks (comments
# and script/style bodies removed), so a `<main>` in a code sample, which is
# escaped to `&lt;main&gt;`, is never counted.
site_pages.each do |file|
  guard(rel_path(file)) do
    mains = tags(read(file), "main").size
    check("#{rel_path(file)}: at most one <main> element",
          "LANDMARK: #{rel_path(file)} has #{mains} <main> elements#{source_note(file)} — a page " \
          "must have one main landmark; the layout already provides it, so use a <div> or " \
          "<section> in the page body") { mains <= 1 }
  end
end

# --------------------------------------------------------------------------
section "SEO: every site page has a <title>, its own canonical URL and Open Graph tags"
# A page whose effective layout (front matter or `_config.yml` default, as
# Jekyll resolved it) is none is standalone HTML the author owns; it is not
# held to the layout's <head> contract. So is a generated page whose source
# this script cannot see only when it is one of the gem's admin pages, which
# `site_pages` already skips.
def standalone?(entry)
  layout = entry[:data]["layout"]
  layout.nil? || layout == false || %w[none null].include?(layout.to_s.strip.downcase)
end

site_pages.each do |file|
  guard(rel_path(file)) do
    owners = claimants(file)
    next if owners.size > 1 || owners.any? { |e| standalone?(e) }

    owner = owners.first
    html = read(file)
    built = rel_path(file)
    check("#{built}: has a <title> element",
          "TITLE: #{built} has no <title> element#{source_note(file)} — the layout's {% seo %} " \
          "tag (or <title>) did not render") { html.match?(/<title\b[^>]*>/i) }

    canonicals = tags(html, "link").select { |l| l["rel"].to_s.downcase.split.include?("canonical") }
                                   .map { |l| norm(l["href"].to_s) }
    og = tags(html, "meta").to_h { |m| [m["property"].to_s, m["content"].to_s] }
    custom = owner && owner[:data]["canonical_url"].to_s.strip
    expected =
      if custom && !custom.empty?
        # jekyll-seo-tag prints `canonical_url:` as given; nothing to predict.
        [norm(custom), norm("#{SITE_URL}#{custom}")]
      else
        [owner && owner[:url], url_path_of(file)].compact
                                                 .map { |p| norm("#{SITE_URL}#{p.sub(%r{/index\.html\z}, '/')}") }
      end
    check("#{built}: exactly one canonical link, pointing at #{expected.first}",
          -> { "canonical: expected #{expected.first}, found #{canonicals.inspect} in #{built}#{source_note(file)}" }) do
      canonicals.size == 1 && expected.include?(canonicals.first)
    end
    check("#{built}: og:title is set and og:url matches the canonical URL",
          -> { "og: expected og:title to be set and og:url to equal the canonical link " \
               "#{canonicals.first.inspect}, found og:title=#{og['og:title'].to_s.inspect} " \
               "og:url=#{og['og:url'].to_s.inspect} in #{built}#{source_note(file)}" }) do
      !og["og:title"].to_s.strip.empty? && canonicals.size == 1 && norm(og["og:url"].to_s) == canonicals.first
    end
  end
end

# The home page's JSON-LD (jekyll-seo-tag, from `social.links`) must carry them as `sameAs`.
# Not at the top of the file: see the note on the later `require "json"`.
require "json"
# Removing the links is a legitimate authoring choice, so nothing is asserted without them.
social_links = config.dig("social", "links") if config["social"].is_a?(Hash)
if social_links.is_a?(Array) && !social_links.empty?
  guard("_site/index.html JSON-LD") do
    ld_json = %r{<script\b[^>]*type=["']application/ld\+json["'][^>]*>(.*?)</script>}mi
    found = nil
    check("_site/index.html: JSON-LD sameAs equals social.links",
          -> { "SAMEAS: expected _site/index.html JSON-LD sameAs #{social_links.inspect} " \
               "(_config.yml social.links), found #{found.inspect}" }) do
      docs = home_html.scan(ld_json).map { |(body)| JSON.parse(body) }
      found = docs.grep(Hash).filter_map { |d| d["sameAs"] }.first
      found == social_links
    end
  end
end

# --------------------------------------------------------------------------
section "post bodies: a post with prose renders it"
# Narrow on purpose. Only a post on the gem's `post` layout whose body has a
# line starting with a letter, and nothing that can make text vanish (Liquid,
# braces/kramdown extensions, HTML comments, script/style/template/textarea),
# is asserted — kramdown always renders such a line as visible text. Empty
# bodies, image-only posts and custom layouts are not asserted.
public_posts.each do |post|
  guard(post[:src]) do
    next unless post[:data]["layout"] == "post" && File.file?(post[:dest]) && claimants(post[:dest]).size == 1

    body = post[:body].to_s
    next unless body.match?(/^[ \t]*[A-Za-z]/)
    next if body.match?(/[{}]|<!--|<\s*(script|style|template|textarea)\b/i)

    inner = div_inner(read(post[:dest]), "post-content")
    next if inner.nil? # a layout without the gem's post-content block: nothing to measure

    check("#{post[:url]} renders its body (#{post[:src]})",
          "POST BODY: #{post[:src]} has text but the post-content block of #{post[:url]} is empty — " \
          "the post layout dropped `{{ content }}`") { clean_html(inner).match?(/\S/) }
  end
end

blog = model.find { |e| e[:kind] == :page && e[:url] == "/blog/" }
guard("/blog/") do
  next unless blog && File.file?(blog[:dest]) && claimants(blog[:dest]).size == 1

  # Posts any /blog/ template keeps: explicitly `published: true` and not
  # feed-excluded (a subset of what blog/index.html's filters admit).
  listed = public_posts.select { |p| p[:data]["published"] == true && p[:data]["feed_exclude"] != true }
  next if listed.empty?

  hrefs = tags(read(blog[:dest]), "a").map { |a| norm(site_path(a["href"].to_s)) }
  check("/blog/ links to at least one of the #{listed.size} published posts",
        "BLOG LIST: /blog/ links to none of the #{listed.size} published posts — the post list " \
        "in blog/index.html did not render") { listed.any? { |p| hrefs.include?(norm(p[:url])) } }
end

# --------------------------------------------------------------------------
section "internal links: every same-site href/src on a site page resolves"
# Resolve a link found on `page` to a root-relative path (no query/fragment).
def resolve_ref(page, ref)
  path = ref.sub(/[?#].*\z/m, "")
  return nil if path.empty? # same-page query/fragment

  unless path.start_with?("/")
    base = page.end_with?("/") ? page : File.dirname(page) + "/"
    path = base + path
  end
  clean = Pathname.new(path).cleanpath.to_s
  path.end_with?("/") && clean != "/" ? "#{clean}/" : clean
end

link_refs = Hash.new { |h, k| h[k] = [] }
page_links = Hash.new { |h, k| h[k] = [] }
site_pages.each do |file|
  guard(rel_path(file)) do
    html = read(file)
    page = url_path_of(file)
    { "a" => "href", "link" => "href", "script" => "src", "img" => "src",
      "iframe" => "src", "source" => "src" }.each do |tag, attr|
      tags(html, tag).each do |t|
        # The canonical link is checked in the SEO section; with `canonical_url:`
        # it may legitimately name a URL this site does not serve.
        next if tag == "link" && t["rel"].to_s.downcase.split.include?("canonical")

        ref = t[attr].to_s.strip
        next if ref.empty? || ref.start_with?("#", "//")

        ref = site_path(ref)
        next if ref.match?(/\A[a-z][a-z0-9+.-]*:/i) # external or mailto:/tel:/data:

        resolved = resolve_ref(page, ref)
        next unless resolved

        link_refs[resolved] << file
        page_links[file] << norm(resolved)
      end
    end
  end
end
check("the home page carries internal links to check (#{link_refs.size} distinct targets in total)",
      "LINKS: no internal link was found on any page — the layout/navigation did not render") do
  !link_refs.empty?
end
link_refs.keys.sort.each do |ref|
  next if reported_missing.include?(norm(ref))

  files = link_refs[ref].uniq
  where = files.first(3).map { |f| "#{url_path_of(f)}#{source_note(f)}" }.join(", ")
  where += " and #{files.size - 3} more" if files.size > 3
  check("link target #{ref} exists in _site (linked from #{where})",
        "BROKEN LINK: #{ref} is not built (linked from #{where} — fix the link in the post " \
        "that renders at that URL, or publish the target)") { !built_file(ref).nil? }
end

# --------------------------------------------------------------------------
section "no unresolved Liquid in the built output"
# The rule never compares rendered text with source text (Markdown rewrites
# text: a pipe becomes a table, `_x_` becomes <em>, `&#123;` decodes). A
# built page is flagged when it contains `{{` or `{%` outside <pre>/<code>/
# <textarea> AND no authored text it could have printed contains a brace in
# any spelling. "Could have printed" is, conservatively:
#   * site data (`_data/**`, `_config.yml`) — rendered everywhere;
#   * front matter and file paths of EVERY collection document and page —
#     titles, tags, descriptions and categories show up in tag clouds, nav,
#     feed chrome and listings that do not link the document;
#   * the whole file of every document in a collection that is not written
#     (it has no URL to link, so a listing could print it unlinked);
#   * its own source: any brace at all for a plain source; for a source that
#     is itself a Liquid template, a brace that can survive rendering;
#   * the whole file of every collection document the page LINKS to — this
#     site's listings (home, /blog/, tag archives, /tools/) print a
#     document's body (its excerpt) only next to a link to it;
#   * for a page Jekyll did not read (a generator's page) or a URL conflict,
#     every authored file, since nothing says what it prints.
# A layout or include that leaks Liquid leaks it into every page that uses it,
# so a page with no brace-bearing inputs (a plain post, /404.html, often the
# home page) catches it.
#
# RESIDUAL BLIND SPOT: a leak is missed on every exempt page — a listing that
# links a post whose body contains a brace, every page while some front matter
# or site data does, and generated tag archives while any authored file does.
# The other half of the trade-off: if a future template printed a document's
# BODY without linking it, a brace in that body would turn this red; the
# listings above are the ones checked to link what they excerpt.
data_brace = (glob(File.join(ROOT, "_data", "**", "*")) + [File.join(ROOT, "_config.yml")])
             .any? { |f| File.file?(f) && read(f).to_s.match?(BRACE_MARKER) }
model_by_file = model.to_h { |e| [u8(e[:file]), e] }
fm_brace = false
any_authored_brace = false
if published_site
  published_site.collections.each_value do |c|
    glob(File.join(c.directory, "**", "*")).select { |f| File.file?(f) }.each do |f|
      guard(rel_path(f)) do
        text = read(f).to_s
        next unless text.match?(BRACE_MARKER) || rel_path(f).match?(BRACE_MARKER)

        any_authored_brace = true
        entry = model_by_file[f]
        front = if !c.write? then text
                elsif entry then entry_parts(entry)[0]
                else
                  m = text.match(FRONT_MATTER)
                  m ? m[1] : text
                end
        fm_brace ||= front.match?(BRACE_MARKER) || rel_path(f).match?(BRACE_MARKER)
      end
    end
  end
end
model.select { |e| e[:kind] == :page }.each do |e|
  guard(e[:src]) do
    hit = entry_parts(e)[0].match?(BRACE_MARKER) || e[:src].match?(BRACE_MARKER)
    fm_brace ||= hit
    any_authored_brace ||= hit
  end
end
doc_brace_by_url = {}
model.reject { |e| e[:kind] == :page }.each do |e|
  guard(e[:src]) { doc_brace_by_url[norm(e[:url])] = true if read(e[:file]).to_s.match?(BRACE_MARKER) }
end

liquid_exempt = lambda do |file|
  next true if data_brace || fm_brace

  owners = claimants(file)
  next any_authored_brace if owners.size != 1

  owner = owners.first
  front, body = entry_parts(owner)
  next true if liquid_template?(body) ? template_brace?(front, body, owner[:data]) : "#{front}#{body}".match?(BRACE_MARKER)

  page_links[file].any? { |url| doc_brace_by_url[url] }
end
LIQUID_TOKEN = /\{\{.{0,60}?\}\}|\{%.{0,60}?%\}|\{[{%].{0,40}/m.freeze
liquid_checked = 0
site_pages.each do |file|
  guard(rel_path(file)) do
    next if liquid_exempt.call(file)

    liquid_checked += 1
    scrubbed = clean_html(read(file)).gsub(%r{<(pre|code|textarea)\b.*?</\1>}mi, "")
    found = scrubbed[LIQUID_TOKEN]
    built = rel_path(file)
    check("#{built} has no unresolved Liquid",
          -> { "UNRESOLVED LIQUID: #{built} contains #{found.to_s.lines.first.to_s.strip.inspect}" \
               "#{source_note(file)}, which no authored text on that page contains — a layout or " \
               "include emitted it without rendering; fix the template that produces it" }) { found.nil? }
  end
end
puts "  (#{liquid_checked} of #{site_pages.size} site pages checked; the rest print authored braces)"
# robots.txt prints only site data; the sitemap prints URLs (from front
# matter and file names), so it is exempt only on a front matter brace.
robots_entry = model.find { |e| e[:url] == "/robots.txt" }
robots_exempt = data_brace || (robots_entry && template_brace?(*entry_parts(robots_entry), robots_entry[:data]))
{ "robots.txt" => robots_exempt, "sitemap.xml" => data_brace || fm_brace }.each do |name, exempt|
  next if exempt

  found = read(File.join(SITE, name)).to_s[LIQUID_TOKEN]
  check("#{name} has no unresolved Liquid",
        "UNRESOLVED LIQUID: _site/#{name} contains #{found.to_s.lines.first.to_s.strip.inspect} — " \
        "its template did not render") { found.nil? }
end

# --------------------------------------------------------------------------
section "Atom feeds: parse, link to built posts, and carry no test fixtures"
ATOM = "http://www.w3.org/2005/Atom"
# Text and attribute values of every element outside <content>/<summary>
# (post bodies, which may legitimately quote Liquid in a code sample).
def feed_chrome_strings(node, out = [])
  return out if %w[content summary].include?(node.name)

  node.attributes.each_value { |a| out << a.value }
  node.texts.each { |t| out << t.value }
  node.elements.each { |child| feed_chrome_strings(child, out) }
  out
end

feed_root = nil
check("feed.xml parses as XML with an Atom <feed> root",
      "FEED: _site/feed.xml is not a valid Atom feed (expected a <feed> element in #{ATOM})") do
  feed_root = parse_xml(File.join(SITE, "feed.xml")).root
  feed_root&.name == "feed" && feed_root.namespace == ATOM
end
self_link = feed_root && REXML::XPath.first(feed_root, "a:link[@rel='self']", "a" => ATOM)
check("feed.xml's self link is #{SITE_URL}/feed.xml",
      "FEED: feed.xml's rel=self link is #{self_link&.attributes&.[]('href').inspect}, " \
      "expected #{SITE_URL}/feed.xml") do
  self_link && norm(self_link.attributes["href"].to_s) == "#{SITE_URL}/feed.xml"
end
entries = feed_root ? REXML::XPath.match(feed_root, "a:entry", "a" => ATOM) : []
limit = (config.dig("feed", "posts_limit") || 10).to_i
feed_posts = public_posts.reject { |p| p[:data]["feed_exclude"] == true }
lower = [feed_posts.size, limit].min
check("feed.xml has between #{lower} and #{limit} entries; found #{entries.size}",
      "FEED: feed.xml has #{entries.size} entries but should have between #{lower} " \
      "(public posts, capped by the feed limit) and #{limit} — a post is missing from the " \
      "feed, or the feed is not limited") { entries.size >= lower && entries.size <= limit }
feed_links = entries.map do |e|
  link = REXML::XPath.first(e, "a:link[@rel='alternate']", "a" => ATOM)
  norm(link&.attributes&.[]("href").to_s)
end
feed_links.each do |href|
  check("feed entry #{href} is a built post on this site",
        "FEED ENTRY: feed.xml links to #{href}, which is not a built page on this site — an " \
        "unpublished or deleted post is still in the feed") do
    href.start_with?("#{SITE_URL}/") && !built_file(href.delete_prefix(SITE_URL)).nil?
  end
end
# An entry's title is the post's own `title:`, which may legitimately be
# empty; only the id (the post URL) is required.
entries.each_with_index do |e, i|
  id = REXML::XPath.first(e, "a:id", "a" => ATOM)&.text.to_s
  check("feed entry #{i + 1} has an id (#{id.inspect})",
        "FEED ENTRY: feed.xml entry #{i + 1} has no <id> — the feed template did not render it") do
    !id.strip.empty?
  end
end
# Outside <content>/<summary> the feed prints front matter (titles, tags,
# categories) and site data only.
if feed_root && !(data_brace || fm_brace)
  found = feed_chrome_strings(feed_root).join("\n")[LIQUID_TOKEN]
  check("feed.xml has no unresolved Liquid outside post bodies",
        "UNRESOLVED LIQUID: feed.xml contains #{found.to_s.lines.first.to_s.strip.inspect} outside " \
        "post bodies — the feed template did not render") { found.nil? }
end

fixture_urls = fixture_posts.map { |p| norm("#{SITE_URL}#{p[:url]}") }
glob(File.join(SITE, "tags", "*", "feed.xml")).each do |path|
  rel = path.delete_prefix("#{SITE}/")
  root = nil
  check("#{rel} parses as XML with an Atom <feed> root",
        "TAG FEED: _site/#{rel} is not a valid Atom feed") do
    root = parse_xml(path).root
    root&.name == "feed" && root.namespace == ATOM
  end
  hrefs = root ? REXML::XPath.match(root, "a:entry/a:link[@rel='alternate']/@href", "a" => ATOM)
                           .map { |a| norm(a.value) } : []
  check("#{rel} lists no test-fixture post",
        "FIXTURE LEAK: _site/#{rel} lists a test-fixture post — fixtures must carry " \
        "`feed_exclude: true` (the platform gem stamps it on `e2e-` post files)") do
    (hrefs & fixture_urls).empty?
  end
end

# --------------------------------------------------------------------------
section "sitemap: parses, lists only built pages, lists every public post"
SITEMAP_NS = "http://www.sitemaps.org/schemas/sitemap/0.9"
sitemap_root = nil
check("sitemap.xml parses as XML with a <urlset> root",
      "SITEMAP: _site/sitemap.xml is not a valid sitemap (expected a <urlset> element in #{SITEMAP_NS})") do
  sitemap_root = parse_xml(File.join(SITE, "sitemap.xml")).root
  sitemap_root&.name == "urlset" && sitemap_root.namespace == SITEMAP_NS
end
loc_nodes = sitemap_root ? REXML::XPath.match(sitemap_root, "s:url/s:loc", "s" => SITEMAP_NS) : []
locs = loc_nodes.map { |l| norm(l.text.to_s.strip) }
check("sitemap.xml lists URLs (#{locs.size})",
      "SITEMAP: sitemap.xml lists no URLs") { !locs.empty? }
locs.each do |loc|
  check("sitemap URL #{loc} is on this site and built",
        "SITEMAP: sitemap.xml lists #{loc} but it is not a built page on this site " \
        "(an unpublished or deleted page is still listed)") do
    loc.start_with?("#{SITE_URL}/") && !built_file(loc.delete_prefix(SITE_URL)).nil?
  end
end
check("sitemap.xml lists no /admin/ or /e2e/ URL",
      "SITEMAP: sitemap.xml lists an /admin/ or /e2e/ URL — those must carry `sitemap: false`") do
  locs.none? { |l| l.start_with?("#{SITE_URL}/admin/", "#{SITE_URL}/e2e/") }
end
check("sitemap.xml lists no /assets/tools/ URL",
      "SITEMAP: sitemap.xml lists a raw /assets/tools/ app page — the indexable page is "       "/tools/<slug>/, so the `assets/tools` defaults scope in _config.yml must set `sitemap: false`") do
  locs.none? { |l| l.start_with?("#{SITE_URL}/assets/tools/") }
end
# Front matter (as Jekyll resolved it) decides what a post's sitemap entry
# must be: public posts are listed; `sitemap: false` posts must be ABSENT; a
# noindex `robots` value alone changes neither (jekyll-sitemap does not read
# `robots`), so it is not asserted.
public_posts.each do |post|
  guard(post[:src]) do
    url = norm("#{SITE_URL}#{post[:url]}")
    if post[:data]["sitemap"] == false
      check("sitemap.xml omits #{post[:url]} (`sitemap: false`)",
            "SITEMAP: post #{post[:url]} (#{post[:src]}) has `sitemap: false` but is listed in " \
            "sitemap.xml") { !locs.include?(url) }
    elsif !noindex_value?(post[:data]["robots"])
      check("sitemap.xml lists public post #{post[:url]}",
            "SITEMAP: public post #{post[:url]} is missing from sitemap.xml (check its front " \
            "matter for sitemap: false or a noindex robots value; source: #{post[:src]})") do
        locs.include?(url)
      end
    end
  end
end
robots = read(File.join(SITE, "robots.txt")).to_s
check("robots.txt points crawlers at #{SITE_URL}/sitemap.xml",
      "ROBOTS: _site/robots.txt has no `Sitemap: #{SITE_URL}/sitemap.xml` line") do
  robots.lines.map(&:strip).include?("Sitemap: #{SITE_URL}/sitemap.xml")
end

# --------------------------------------------------------------------------
section "test fixtures stay out of every public listing"
listing_pages = [File.join(SITE, "index.html"), File.join(SITE, "blog", "index.html")] +
                glob(File.join(SITE, "tags", "**", "index.html"))
listing_pages = listing_pages.select { |f| File.file?(f) }.sort
fixture_posts.each do |post|
  guard(post[:src]) do
    absolute = norm("#{SITE_URL}#{post[:url]}")
    relative = norm(post[:url])
    check("fixture #{post[:src]} is not in sitemap.xml",
          "FIXTURE LEAK: test fixture #{post[:src]} is listed in sitemap.xml — fixtures must " \
          "carry `sitemap: false`") { !locs.include?(absolute) }
    check("fixture #{post[:src]} is not in feed.xml",
          "FIXTURE LEAK: test fixture #{post[:src]} is listed in feed.xml — fixtures must carry " \
          "`feed_exclude: true`") { !feed_links.include?(absolute) }
    listing_pages.each do |file|
      next if claimants(file).include?(post) # the fixture IS this page (a URL conflict)

      hrefs = tags(read(file), "a").map { |a| norm(a["href"].to_s) }
      check("fixture #{post[:src]} is not linked from #{url_path_of(file)}",
            "FIXTURE LEAK: test fixture #{post[:src]} is linked from #{url_path_of(file)} — " \
            "listing templates must skip `feed_exclude` posts") do
        !hrefs.include?(relative) && !hrefs.include?(absolute)
      end
    end
  end
end
model.select { |e| e[:kind] == :e2e }.each do |canary|
  guard(canary[:src]) do
    next unless File.file?(canary[:dest]) && claimants(canary[:dest]).size == 1

    check("#{canary[:src]} canary page is noindex",
          "CANARY: #{canary[:url]} (#{canary[:src]}) is not noindex — e2e canaries must carry a " \
          "robots noindex meta") { noindex?(read(canary[:dest])) }
  end
end

# --------------------------------------------------------------------------
section "admin: the rendered Decap config parses and points at this site"
check("_site/admin/index.html was built",
      "MISSING FILE: _site/admin/index.html was not built — the CMS admin page is gone") do
  File.file?(File.join(SITE, "admin", "index.html"))
end
admin = nil
check("_site/admin/config.yml exists and parses as a YAML mapping",
      "ADMIN CONFIG: _site/admin/config.yml is missing, empty, or not a YAML mapping — the " \
      "Decap CMS cannot load") do
  text = read(File.join(SITE, "admin", "config.yml"))
  raise CheckError, "_site/admin/config.yml was not built" if text.nil?

  admin = yaml_load(text, "_site/admin/config.yml")
  admin.is_a?(Hash)
end
admin = {} unless admin.is_a?(Hash)

# This site's own repository: _config.yml `cms.repository`, else the CI
# environment, else the git remote.
def expected_repo(config)
  repo = config.dig("cms", "repository").to_s.strip
  repo = ENV["GITHUB_REPOSITORY"].to_s.strip if repo.empty?
  if repo.empty?
    remote = begin
      out, status = Open3.capture2e("git", "-C", ROOT, "remote", "get-url", "origin")
      status.success? ? out.strip : ""
    rescue StandardError
      ""
    end
    repo = remote[%r{github\.com[:/]([^/]+/[^/]+?)(?:\.git)?\z}, 1].to_s
  end
  repo
end

def deep_values(node)
  case node
  when Hash then node.values.flat_map { |v| deep_values(v) }
  when Array then node.flat_map { |v| deep_values(v) }
  else [node.to_s]
  end
end

backend = admin["backend"]
backend_values = backend.is_a?(Hash) ? deep_values(backend).map { |v| v.sub(%r{/\z}, "") } : []
repo = expected_repo(config)
if repo.empty?
  puts "  note admin backend repo not asserted: no cms.repository in _config.yml, no GITHUB_REPOSITORY, no git remote"
else
  check("admin backend points at this repository (#{repo})",
        "ADMIN CONFIG: the admin backend does not mention #{repo} — the CMS would commit to " \
        "the wrong repository (check `cms.repository` in _config.yml and the platform's admin renderer)") do
    backend_values.include?(repo)
  end
end
oauth = config.dig("cms", "oauth_base_url").to_s.sub(%r{/\z}, "")
unless oauth.empty?
  check("admin backend carries the OAuth base URL from _config.yml (#{oauth})",
        "ADMIN CONFIG: the admin backend does not mention the OAuth base URL #{oauth} from " \
        "_config.yml `cms.oauth_base_url` — CMS sign-in would fail") { backend_values.include?(oauth) }
end
if admin.key?("site_url")
  check("admin site_url is #{SITE_URL}",
        "ADMIN CONFIG: admin site_url is #{admin['site_url'].inspect}, expected #{SITE_URL}") do
    admin["site_url"].to_s.chomp("/") == SITE_URL
  end
end
admin_collections = element_names(admin["collections"])
check("admin config has a collection that edits _posts",
      "ADMIN CONFIG: no collection in the admin config edits `_posts` — the CMS could not " \
      "write posts") do
  Array(admin["collections"]).any? do |c|
    c.is_a?(Hash) && (c["folder"].to_s.chomp("/") == "_posts" || c["name"] == "posts")
  end
end
# Projects switched off on the site (`collections.projects.output: false`) means a
# published project renders nowhere, so the admin must not offer the collection (#4082).
projects_cfg = config.dig("collections", "projects")
if projects_cfg.is_a?(Hash) && projects_cfg["output"] == false
  check("the admin config hides the projects collection while projects output is off",
        "ADMIN CONFIG: _config.yml sets `collections.projects.output: false` but the rendered admin " \
        "config still has a `projects` collection — editors could publish projects that render " \
        "nowhere; leave `projects` out of `cms.base_collections` in _config.yml") do
    !admin_collections.include?("projects")
  end
end
seam = read(File.join(ROOT, "admin", "collections.site.yml"))
seam_names = seam ? element_names(yaml_load(seam, "admin/collections.site.yml")) : []
seam_names.each do |name|
  check("site-owned collection #{name.inspect} is in the rendered admin config",
        "ADMIN CONFIG: admin/collections.site.yml declares collection #{name.inspect} but the " \
        "rendered admin config does not have it — the platform's admin renderer did not splice it in") do
    admin_collections.include?(name)
  end
end

# The Tools slug becomes /tools/<slug>/ and the filename; Decap accepts any text
# unless the field carries a `pattern`, so "My Tool!" saved as-is (#4083).
seam_tools = (seam ? yaml_load(seam, "admin/collections.site.yml") : nil)
seam_tools = Array(seam_tools).find { |c| c.is_a?(Hash) && c["name"] == "tools" }
if seam_tools
  slug_field = Array(seam_tools["fields"]).find { |f| f.is_a?(Hash) && f["name"] == "slug" }
  slug_regex, slug_message = slug_field && Array(slug_field["pattern"])
  check("the Tools slug field only accepts lowercase letters, numbers and dashes",
        "ADMIN CONFIG: the `slug` field of the Tools collection in admin/collections.site.yml has no " \
        "`pattern` (or one that accepts \"My Tool!\" or rejects \"my-tool\") — editors could save a " \
        "URL slug that is not a clean /tools/<slug>/ path; add `pattern: ['^[a-z0-9]+(-[a-z0-9]+)*$', " \
        "'<plain-language message>']`") do
    re = slug_regex && Regexp.new(slug_regex.to_s)
    !re.nil? && !slug_message.to_s.strip.empty? && re.match?("my-tool-2") && !re.match?("My Tool!")
  end
end

# A Tool with no `embed_src` publishes as a title with nothing to open, yet the
# /tools/ card still says "Open tool" (#4116). Decap only blocks that when the
# field is `required`.
if seam_tools
  embed_field = Array(seam_tools["fields"]).find { |f| f.is_a?(Hash) && f["name"] == "embed_src" }
  check("the Tools embed_src field is required",
        "ADMIN CONFIG: the `embed_src` field of the Tools collection in admin/collections.site.yml is " \
        "not `required: true` — editors could publish a Tool with no embed, which renders as an empty " \
        "page behind an \"Open tool\" card; set `required: true` and keep a hint saying why") do
    !embed_field.nil? && embed_field["required"] == true && !embed_field["hint"].to_s.strip.empty?
  end
end

# --------------------------------------------------------------------------
section "GHA-bench widget: the weight sliders always total 100%"
# adamdaniel.ai/blog/introducing-gha-bench/ carries an inline widget (class
# `bws-widget`) whose four range inputs must always sum to 100. Browsers snap an
# input's value to its `step`, so an unrounded redistribution drifted to 100.5%
# (issue #4114). The built page's range inputs and inline script go to
# scripts/check-bws-widget.js, which replays Home/End/odd values with a fake DOM
# that snaps like a browser. A post without the widget is not asserted, and
# neither is anything when Node is unavailable (guard() turns that into a WARN).
BWS_CHECK = File.join(ROOT, "scripts", "check-bws-widget.js")
# Required here, not at the top: a top-level `require "json"` activates Ruby's
# bundled json before `SiteModel.load` runs `bundler/setup`, and the lockfile's
# newer json then raises Gem::LoadError (a plain `ruby` run, as in CI).
require "json"
public_posts.each do |post|
  guard(post[:src]) do
    html = File.file?(post[:dest]) ? read(post[:dest]) : nil
    next unless html && html.include?("bws-widget")

    inputs = tags(html, "input").select { |i| i["id"].to_s.start_with?("bws-") && i["type"] == "range" }
    script = html.scan(%r{<script\b[^>]*>(.*?)</script\s*>}mi).flatten.find { |body| body.include?("bws-") }
    next if inputs.empty? || script.nil?

    unless File.file?(BWS_CHECK)
      puts "  WARN #{BWS_CHECK} is missing; the widget check was skipped"
      next
    end
    payload = JSON.generate("inputs" => inputs.map { |i| i.slice("id", "min", "max", "step", "value") },
                            "script" => script)
    out, status = Open3.capture2e("node", BWS_CHECK, stdin_data: payload)
    check("#{post[:url]}: the #{inputs.size} weight sliders total exactly 100% after every move",
          -> { "WIDGET WEIGHTS: #{post[:url]} (#{post[:src]}): " \
               "#{out.lines.grep(/^FAIL/).first(3).map { |l| l.sub(/^FAIL /, "").strip }.join("; ")}" }) do
      status.success?
    end
  end
end

# --------------------------------------------------------------------------
# The regression matrix runs from this entrypoint so that a bare local run
# proves both the build and the verifier. cms-platform's `site-verify.yml`
# runs the same matrix in its own "self-tests" step, and skips it on a pull
# request that changes CMS content only (a post cannot change the verifier);
# it sets SITE_VERIFY_SELF_TESTS_HANDLED=true on this script's step to say the
# matrix is dealt with. Without that signal this script ran the matrix a
# second time on every pull request, about 3.6 minutes each, and would run it
# on every post. Only the exact value "true" skips: anything else runs it.
matrix_handled = ENV["SITE_VERIFY_SELF_TESTS_HANDLED"] == "true"
puts "  note the regression matrix is left to the workflow (SITE_VERIFY_SELF_TESTS_HANDLED=true)" if
  matrix_handled && !ARGV.include?("--artifacts-only")
unless ARGV.include?("--artifacts-only") || matrix_handled
  matrix_path = File.join(ROOT, "scripts", "test-verify-build-artifacts.rb")
  matrix_available = check("REGRESSION MATRIX is present") do
    raise CheckError, "REGRESSION MATRIX: scripts/test-verify-build-artifacts.rb is missing" unless
      File.file?(matrix_path)

    true
  end
  if matrix_available
    check("REGRESSION MATRIX passes") do
      matrix_passed = system({ "JEKYLL_NO_BUNDLER_REQUIRE" => nil }, "bundle", "exec", "ruby",
                             matrix_path, chdir: ROOT)
      unless matrix_passed
        status = $?
        result = status&.exited? ? "exit status #{status.exitstatus}" : "signal #{status&.termsig}"
        raise CheckError, "REGRESSION MATRIX: failed with #{result}"
      end
      true
    end
  end
end

puts
unless $warnings.empty?
  puts "#{$warnings.size} warning(s) — the verifier skipped what it could not process (not a failure):"
  $warnings.each { |w| puts "  - #{w}" }
end
if $failures.empty?
  puts "All #{$checks} build-artifact assertions passed."
  exit 0
else
  puts "#{$failures.size} of #{$checks} assertion(s) FAILED:"
  $failures.each { |f| puts "  - #{f}" }
  exit 1
end
rescue StandardError => e
  puts
  puts "FAIL the verifier itself crashed (#{e.class}: #{e.message.lines.first.to_s.strip}) " \
       "at #{e.backtrace&.first} — this is a bug in scripts/verify-build-artifacts.rb, not in the content"
  exit 1
end
