#!/usr/bin/env ruby
# frozen_string_literal: true

# Unit tests for _includes/hero-links.html, the homepage hero's link rail picked
# in docs/design/links-playground.html (variant 1 "Divided rail", ord=blog,
# li=rule, rss=hero, ic=off): Blog, RSS, Mastodon, Substack, HN, a divider,
# then About and LinkedIn. No build, no network:
#
#   ruby scripts/test-hero-links-include.rb
#
# Plain assertions, no test framework: minitest is a bundled gem a bare Ruby
# may not be able to load.

begin
  require "liquid"
rescue LoadError
  ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)
  require "bundler/setup"
  require "liquid"
end
require "rexml/document"

SOURCE = File.read(File.expand_path("../_includes/hero-links.html", __dir__), encoding: "UTF-8")

module Filters
  def relative_url(input) = input
end

PROFILES = {
  "mastodon" => "https://hachyderm.io/@superoutrigger",
  "linkedin" => "https://www.linkedin.com/in/adam-s-daniel",
  "substack" => "https://adamdanielai.substack.com"
}.freeze

def render(profiles: PROFILES, hn: nil)
  site = { "cross_post" => { "profiles" => profiles }, "hero" => { "hacker_news_id" => hn } }
  Liquid::Template.parse(SOURCE).render({ "site" => site }, filters: [Filters])
end

def root(html) = REXML::Document.new("<r>#{html}</r>").root
def links(html) = REXML::XPath.match(root(html), ".//a")
def labels(html) = links(html).map { |a| a.text.to_s.strip }
def link(html, label) = links(html).find { |a| a.text.to_s.strip == label }

$failures = []
def test(name)
  yield
  puts "  ok   #{name}"
rescue StandardError => e
  puts "  FAIL #{name}: #{e.message}"
  $failures << name
end

def expect(condition, message)
  raise message unless condition
end

test "reading links come in playground order, then About and LinkedIn" do
  got = labels(render(hn: "someone"))
  expect(got == %w[Blog RSS Mastodon Substack HN About LinkedIn], got.inspect)
end

test "hrefs come from the site config" do
  html = render(hn: "someone")
  want = {
    "Blog" => "/blog/", "RSS" => "/feed.xml",
    "Mastodon" => PROFILES["mastodon"], "Substack" => PROFILES["substack"],
    "HN" => "https://news.ycombinator.com/submitted?id=someone", "About" => "/about/",
    "LinkedIn" => PROFILES["linkedin"]
  }
  want.each { |label, href| expect(link(html, label)&.attributes&.[]("href") == href, "#{label}: #{html}") }
end

test "HN is left out until hero.hacker_news_id is set" do
  expect(!labels(render(hn: nil)).include?("HN"), labels(render(hn: nil)).inspect)
  expect(!labels(render(hn: "")).include?("HN"), labels(render(hn: "")).inspect)
end

test "a missing profile drops its link" do
  got = labels(render(profiles: PROFILES.reject { |k, _| k == "substack" }))
  expect(got == %w[Blog RSS Mastodon About LinkedIn], got.inspect)
end

test "About stays after the divider when LinkedIn is not configured" do
  r = root(render(profiles: PROFILES.reject { |k, _| k == "linkedin" }))
  groups = REXML::XPath.match(r, ".//*[contains(@class,'hero-links-group')]")
  expect(REXML::XPath.match(groups[1], ".//a").map { |a| a.text.to_s.strip } == ["About"], groups[1].to_s)
end

test "About and LinkedIn sit after an aria-hidden divider, apart from the reading links" do
  r = root(render(hn: "someone"))
  groups = REXML::XPath.match(r, ".//*[contains(@class,'hero-links-group')]")
  expect(groups.size == 2, "expected 2 groups, got #{groups.size}")
  expect(REXML::XPath.match(groups[1], ".//a").map { |a| a.text.to_s.strip } == %w[About LinkedIn], groups[1].to_s)
  rule = REXML::XPath.first(r, ".//*[contains(@class,'hero-links-rule')]")
  expect(rule && rule.attributes["aria-hidden"] == "true", rule.to_s)
  kids = REXML::XPath.match(r, "./*/*")
  expect(kids.index(rule) == 1, "divider must sit between the two groups")
end

# One rule for every link on the site: it opens in the same tab, like the
# theme footer's profile links (cms-platform#737, owner decision 2026-11-17).
test "no link opens a new tab; external ones keep noopener noreferrer" do
  html = render(hn: "someone")
  links(html).each { |a| expect(a.attributes["target"].nil?, a.to_s) }
  %w[Mastodon Substack HN LinkedIn].each do |l|
    rel = link(html, l).attributes["rel"].to_s.split
    expect(rel.include?("noopener") && rel.include?("noreferrer"), "#{l}: #{link(html, l)}")
  end
  expect(link(html, "Mastodon").attributes["rel"].to_s.split.include?("me"), link(html, "Mastodon").to_s)
end

test "LinkedIn keeps its accessible name" do
  a = link(render, "LinkedIn")
  expect(a.attributes["aria-label"] == "Adam Daniel on LinkedIn", a.to_s)
end

# axe label-content-name-mismatch / WCAG 2.5.3 (Label in Name): a link whose
# aria-label replaces its text must still contain the words it shows, so a
# voice-control user can say what they see.
def visible_text(el)
  return "" if el.attributes["aria-hidden"] == "true"

  el.children.map { |c| c.is_a?(REXML::Text) ? c.value : (c.is_a?(REXML::Element) ? visible_text(c) : "") }.join
end

test "every aria-label contains the link's visible text" do
  labeled = links(render(hn: "someone")).select { |a| a.attributes["aria-label"] }
  expect(labeled.map { |a| a.text.to_s.strip }.sort == %w[HN LinkedIn], labeled.map(&:to_s).inspect)
  labeled.each do |a|
    shown = visible_text(a).gsub(/\s+/, " ").strip
    expect(a.attributes["aria-label"].downcase.include?(shown.downcase),
           "aria-label #{a.attributes['aria-label'].inspect} does not contain the visible text #{shown.inspect}")
  end
end

puts "#{$failures.empty? ? 'All' : "#{$failures.size} FAILED of"} 9 hero-links tests#{$failures.empty? ? ' passed' : ''}."
exit($failures.empty? ? 0 : 1)
