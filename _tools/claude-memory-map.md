---
published: true
title: Claude Memory Map
slug: claude-memory-map
description: An interactive map of what Claude remembers — pick the ways you use Claude, or one memory source, and see which memories reach each kind of session.
featured: true
embed_src: /assets/tools/claude-memory-map/
source_url: https://github.com/Adam-S-Daniel/claude-memory-map
---
Claude keeps separate memories in different places — and which ones follow you
around depends on *how* you use it. A chat, a Project, Claude Code on your
computer, the same Claude Code in the cloud, Cowork tasks: each reads and writes
a different set of stores.

This tool turns that into something you can see. Check the ways you actually
use Claude, and the map shows which memory each one reads, which it writes, and
which stores they share. Or start from one memory source — a repo's
`AGENTS.md`, for example — and see every kind of session it reaches. Columns and
Constellation are two views of the same facts, and **Full labels** spells out
Anthropic's own terms when you want them. Your selections live in the page's
address, so a link brings back exactly what you were looking at.

It's a single self-contained page: the map is built in your browser and nothing
is sent anywhere. Every link on it says what it rests on — a sentence quoted
from Anthropic's documentation, something seen in real sessions, or, in a few
marked cases, an inference. The [source is on GitHub]({{ page.source_url }}).
