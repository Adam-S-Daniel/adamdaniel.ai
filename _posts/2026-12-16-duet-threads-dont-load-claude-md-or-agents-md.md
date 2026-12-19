---
title: "Claude Duet threads don't load CLAUDE.md, or AGENTS.md"
slug: duet-threads-dont-load-claude-md-or-agents-md
date: 2026-12-16 11:00:00 -0500
tags:
  - ai
published: false
test_fixture: false
---
<!-- PLACEHOLDER DRAFT, not for publishing as is. Evidence notes at the bottom. -->

Every Claude Code session I start on my laptop opens with my user-level `CLAUDE.md` already in context, and the moment it touches a file in a repo, that repo's `CLAUDE.md` (and the `AGENTS.md` it imports) shows up too. That's how my [_agent-guidance](https://github.com/Adam-S-Daniel/_agent-guidance) rules reach every session. Claude Duet threads, as far as I can tell, get neither.

## What I found

Two Duet threads did real repo work for me on December 16 — one built nightly GoAccess reports into [cms-platform](https://github.com/Adam-S-Daniel/cms-platform), the other researched open source analytics for this site. In both:

- The thread started with no working directory and no checkout. Each one cloned its repos itself, into a folder outside the directory the session was running in.
- My user-level `~/.claude/CLAUDE.md` was on the machine before either thread started, but nothing the system handed the model contained it. The thread only saw it by running `cat` on it.
- No system-supplied copy of a repo's `CLAUDE.md` or `AGENTS.md` appeared either. Each thread read them with its own tool calls.

The docs explain why AGENTS.md doesn't get a different answer. Claude Code [reads `AGENTS.md` natively](https://code.claude.com/docs/en/memory#agents-md) as of v2.1.277 (these threads ran v2.1.349), but [from the same places as `CLAUDE.md`](https://code.claude.com/docs/en/memory#when-claude-code-reads-agents-md): the working directory and the directories above it at startup, and [subdirectories of it on demand](https://code.claude.com/docs/en/memory#how-claude-md-files-load). A repo cloned somewhere else is in none of those places.

## Why it matters

TODO: the cost. My project instructions now tell every thread to "read ~/.claude/CLAUDE.md in full, then the repo's AGENTS.md." That's a workaround, and it leaks: the GoAccess thread read the file in pieces, answered `fleet-guidance check: none` when the right answer was the check value, and corrected itself only later ("I had searched ~/.claude/CLAUDE.md in pieces instead of reading it in full").

TODO: what I'd like Duet to do, and what I'm doing meanwhile (checks and hooks over guidance, since those work whether or not a file loads).

<!--
Evidence notes (remove before publishing):
- Sources: the event logs of two Duet threads from 2026-12-16 (sessions API, `v1/code/sessions/<id>/events`), runtime "ccs", claude_code_version 2.1.349-ccs, startup_timing.entrypoint "sdk-ts", plugins [], init cwd "" (later "/home/user"). Clones went to /home/claude/<repo>. The init record has no memory_paths, settingSources or instructions field.
- ~/.claude/CLAUDE.md carried "guidance-marker: fleet-full" and a delivery stamp 41 minutes (GoAccess thread) and about 5 hours (analytics thread) before the thread started. No system-supplied event in either log contains "Contents of", "guidance-marker", or the repo files' text.
- The GoAccess thread called the repo-registration tool (register_repo_root, reload_claude_md: true). Its reply: the repo's "CLAUDE.md or AGENTS.md and its rules will appear as a system-reminder on the next turn", and if none appears after the next tool call, Read them yourself. The thread read them itself one tool call later. CAVEAT: the events API does not record system-reminder attachments at all, and the fuller teleport-events transcript returned 403 for both threads, so whether that promised reminder arrived is not visible. This is the one gap.
- Earlier Duet sessions on the same runtime with full transcripts (Dec 9, Dec 13), one with a 160 KB system-prompt snapshot: no "Contents of", no AGENTS.md, no guidance marker anywhere. Neither worked in a repo, so they only speak to the user-level file.
- claude-memory-map's observed table already shows this: duet / cloud-ccs reads user CLAUDE.md, project CLAUDE.md and AGENTS.md (R) but never loads them (L). https://github.com/Adam-S-Daniel/claude-memory-map/blob/main/docs/observed-memory.md
- Docs: SDK loads CLAUDE.md when the setting sources are on, and default query() turns them on: https://code.claude.com/docs/en/agent-sdk/modifying-system-prompts#claude-md-files-for-project-level-instructions . Plain Claude Code cloud sessions: repo CLAUDE.md carries over (part of the clone), user ~/.claude/CLAUDE.md does not: https://code.claude.com/docs/en/cloud-environments#what-carries-over-from-your-setup
- Contrast (local CLI on my laptop, same day): user CLAUDE.md loaded at start, and reading one file inside a local claude-memory-map checkout brought in a system-reminder with that repo's CLAUDE.md and the AGENTS.md it imports.
- To close the caveat: a canary test. Put a unique string in a scratch repo's AGENTS.md (no CLAUDE.md), start a Duet thread, have it register the repo, then ask it to repeat the string with no tool calls. Repeat with the string in CLAUDE.md.
-->
