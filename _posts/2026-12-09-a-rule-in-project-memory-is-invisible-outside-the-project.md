---
published: false
title: A rule that lives only in project memory is invisible outside the project
date: 2026-12-09 10:30:00 -0500
tags:
  - ai
slug: a-rule-in-project-memory-is-invisible-outside-the-project
test_fixture: false
---
Claude’s [new project system](https://claude.com/resources/articles/projects-redesigned) really elevated my coding productivity. 

When people worry about AI memory, the worry is usually that it remembers too much. In my day-to-day use of Claude Code, the real risk runs the other way: a rule that sits only in project memory is invisible outside that project.

Claude's project memory is good at what it does. A note saved in one project is retrieved in that project's threads, so the lesson sticks — there. Open a session in another project, or another repo, and that lesson simply doesn't exist. Nothing warns you. The agent that "knows" the rule and the agent that doesn't look exactly the same until the second one repeats the mistake.

So I now move any rule that applies beyond one project into places every session gets: my central guidance file ([_agent-guidance](https://github.com/Adam-S-Daniel/_agent-guidance), installed into every session's user-level instructions), a skill, or — better, when a commit can show it — a git check or hook. (I [promised to write about that system](/blog/codex-auto-review-just-allowed-codex-to-kill-all-my-running-processes/) back in October; this is a first slice of it.)

## A before-and-after I can actually measure

On August 18, [_agent-guidance PR 42](https://github.com/Adam-S-Daniel/_agent-guidance/pull/42) moved five rules that existed only in one machine's private agent memory into the central guidance. In the PR's own words, they had been "reaching exactly one agent on one machine." One of them was titled "The watch finished is not CI passed": a session had reported CI green while e2e and lint were failing, because piping a test run into another command hides its exit code. The rule told agents to read the test command's own exit status (`${PIPESTATUS[0]}` in bash) before claiming success.

Searching my pull requests for `PIPESTATUS`: zero before August 18. Since then, 11, across five repos. The first came the next evening, in [this site's PR 3221](https://github.com/Adam-S-Daniel/adamdaniel.ai/pull/3221), which reported a hook check as "exit 0 (captured via `PIPESTATUS`)." Others followed in [cms-platform](https://github.com/Adam-S-Daniel/cms-platform/pull/368), [agentskills](https://github.com/Adam-S-Daniel/agentskills/pull/148), and [skills-evals](https://github.com/Adam-S-Daniel/skills-evals/pull/907).

To be fair to the counter-argument: none of those PRs cites the rule, and `PIPESTATUS` is a common bash idiom. I'm guessing the guidance is the cause — the timing and the spread across unrelated repos point that way — but it's correlation, not proof.

## What I changed

TODO: the November case ([PR 567](https://github.com/Adam-S-Daniel/_agent-guidance/pull/567), a rule that "lived only in one project's memory"), the December 9 standing rule and the weekly memory curation "reach" step ([PR 707](https://github.com/Adam-S-Daniel/_agent-guidance/pull/707)), and why always-loaded guidance comes last in line (it costs context in every session, so a check, hook, or skill goes first).

<!--
Evidence notes (remove before publishing):
- PR 42 merged 2026-08-18 11:53 AM ET. Body: rules "existed only in one machine's private Claude Code agent-memory store — reaching exactly one agent on one machine". This was Claude Code's local agent memory, not claude.ai project memory: the closest measured analog.
- GitHub search, is:pull-request user:Adam-S-Daniel PIPESTATUS: 0 created before 2026-08-18, 11 on or after (checked 2026-12-09). Repos: adamdaniel.ai, cms-platform, agentskills, skills-evals, _agent-guidance.
- PR 567 (merged 2026-11-23) is the true project-memory case; no later use found yet.
- The rule's current base.md wording has since been rewritten around the grep -q pipe race; the PIPESTATUS form is the August text.
-->
