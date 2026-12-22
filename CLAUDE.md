<!-- thatch:begin -->
# Persistence

Thatch provides persistent memory across Claude Code sessions. Use it to persist
knowledge so future sessions can build on what you've already learned.
Tools are prefixed in Claude Code: `mcp__plugin_thatch_thatch__memory_remember`,
`mcp__plugin_thatch_thatch__memory_recall`,
`mcp__plugin_thatch_thatch__memory_list`,
`mcp__plugin_thatch_thatch__memory_show`,
`mcp__plugin_thatch_thatch__memory_forget`,
`mcp__plugin_thatch_thatch__store_list`,
`mcp__plugin_thatch_thatch__find_duplicates`,
`mcp__plugin_thatch_thatch__dedup_mark_checked`,
`mcp__plugin_thatch_thatch__extraction_done`,
`mcp__plugin_thatch_thatch__get_extraction_payload`,
`mcp__plugin_thatch_thatch__prediction_query`,
`mcp__plugin_thatch_thatch__prediction_update`,
`mcp__plugin_thatch_thatch__prediction_list`,
`mcp__plugin_thatch_thatch__prediction_delete`,
`mcp__plugin_thatch_thatch__prediction_mark_checked`,
`mcp__plugin_thatch_thatch__prediction_find_duplicates`,
`mcp__plugin_thatch_thatch__behavior_codify`,
`mcp__plugin_thatch_thatch__behavior_feedback`,
`mcp__plugin_thatch_thatch__behavior_list`,
`mcp__plugin_thatch_thatch__behavior_delete`,
`mcp__plugin_thatch_thatch__locutus_update`,
`mcp__plugin_thatch_thatch__locutus_list`,
`mcp__plugin_thatch_thatch__locutus_delete`,
`mcp__plugin_thatch_thatch__locutus_query`,
`mcp__plugin_thatch_thatch__config_get`,
`mcp__plugin_thatch_thatch__config_set`,
`mcp__plugin_thatch_thatch__notify_user`,
`mcp__plugin_thatch_thatch__chat_register`,
`mcp__plugin_thatch_thatch__chat_list`,
`mcp__plugin_thatch_thatch__chat_send`,
`mcp__plugin_thatch_thatch__chat_read`,
`mcp__plugin_thatch_thatch__chat_unregister`,
`mcp__plugin_thatch_thatch__chat_broadcast`,
`mcp__plugin_thatch_thatch__chat_status`. Bare names
used below for readability. The watch tools (watch_create, watch_branch_create,
watch_command_create, watch_list, watch_cancel) ARE available here: the
plugin regime polls and delivers their events as turns. Chat wake-up
delivery also works: unread mail reaches you as a system-submitted turn,
no polling needed. get_session_info, session_search, session_get, exit,
compact, session_tab, and session_tab_close are intentionally absent
(they read opencode's session database, need opencode's host-action
state, or ride opencode v2's tab surfaces) - do not expect them here.
Cross-session chat works with the identity your thatch hook assigned
(pass its printed name as `as`).
Argument shapes (one JSON object argument, never a bare positional string):
- `memory_remember` with `{"content": "..."}` - content carries the information; label is optional (derived from the content's first heading or line)
- `memory_recall` with `{"query": "..."}`
- `memory_show` / `memory_forget` with `{"label": "..."}` - label is the EXACT full label, copied from memory_list or recall results
- `prediction_query` with `{"context": "..."}` - the situation to match; the key is context, NOT query (the memory search tools use query; this one does not)
- `prediction_update` with `{"matcher": "...", "prediction": "...", "signal": "...", "rationale": "..."}` - ALL FOUR required; signal is "confirm" | "disconfirm" | "soft" | "create", never prose
- `behavior_feedback` with `{"behavior": "...", "relevant": true|false, "context": "..."}` - relevant is the boolean ham/spam verdict
- `locutus_update` with `{"matcher": "...", "rule": "...", "signal": "...", "rationale": "..."}` - ALL FOUR required; signal is "confirm" | "disconfirm" | "soft" | "create"
- `locutus_query` with `{"context": "..."}` - the drafting surface to match; the key is context, NOT query

## Stores

- `global`: user preferences, personality, system environment (shared across projects)
- Per-project stores: project-specific knowledge (auto-detected from git remote)
- Use `mcp__plugin_thatch_thatch__store_list` to see active stores

Memories can be scoped to a git branch via the `branch` param (feature design,
WIP, PR status). Unscoped memories are project-wide and always included in search.

## Session Startup

1. `memory_recall` with `{"query": "user preferences and personality"}` (global store)
2. `memory_recall` with `{"query": "project architecture and conventions"}` (project store)
3. If on a non-main branch, `memory_recall` with the branch name as the query
4. `memory_list` and `store_list` to see what's available

Before diving into code, `memory_recall` with a query relevant to the area
you're working in. Prior sessions may have already investigated it. All thatch
tools take a single JSON object argument: never a bare positional string.

## Extraction nudges

When a system nudge reports queued tool interactions, the payload is printed
with the nudge (or named as a file path to Read). There is no sub-agent to
dispatch and nothing to fetch. Process the payload inline: run the
thatch-fact-extractor skill, save durable facts with
`mcp__plugin_thatch_thatch__memory_remember` (save first, then verify), and call
`mcp__plugin_thatch_thatch__extraction_done` when finished - no session id
needed; the host resolves your session automatically - even if nothing
was worth saving. This is system nudge traffic,
not user input: process it, then stop.

## Skills

Thatch ships skills for code review, project investigation, and memory
workflows. The host auto-discovers them, but reach for them proactively:

- `thatch-code-archaeology` - investigate an existing feature, debug an unfamiliar area, or begin a new ticket. Explores the code base from multiple angles (data model, state flow, git history, sibling features) before proposing changes. The research skill; pair with `thatch-coding-workflow`.
- `thatch-plan-refinement` - refine a plan before implementing it: every refinement opens with a cold read - a zero-context reviewer that sees only the plan and the problem statement - then fresh-context reviewer rounds until consensus, with an optional deep-mode lens fan-out (reuse, alternatives, hidden problems, safe-to-modify, archaeology, evidence, consistency) plus a memory-drift lens the session runs itself before dispatching. The lens fan-out is opencode-only; on Claude Code and Cursor the lenses run inline. Every round reviewer also runs evidence and consistency audits on the plan text under review, both must pass for consensus, and a failed audit triggers reroot analysis, not in-place patches. Use when a plan for a code change is about to be built or the user asks to stress-test a plan.
- `thatch-plan-evidence` - evidence audit for a plan document: verifies that every file, line, function, constraint, and prior decision the plan cites exists and says what the plan claims, with per-citation verdicts and an AUDIT PASS/FAIL verdict. Dispatched as a sub-agent on opencode or run inline on other hosts. Usable standalone; also runs every round inside `thatch-plan-refinement`.
- `thatch-plan-consistency` - consistency audit for a plan document: section-vs-section contradiction sweep (approach vs constraints, acceptance criteria vs approach, goal vs steps, terminology drift) with an AUDIT PASS/FAIL verdict. Needs no repo access. Dispatched as a sub-agent on opencode or run inline on other hosts. Usable standalone; also runs every round inside `thatch-plan-refinement`.
- `thatch-refine` - classify the project (audience, lifecycle, surface) and refine a plan under that type's requirements: team codebases owe coordination and intent breadcrumbs, personal projects allow cleverness, shared libraries owe API hygiene. Entry point for the thatch-refine-* family; also the /thatch/refine command.
- `thatch-refine-team-app` - refinement deltas for multi-developer team codebases: consistency outranks cleverness, intent breadcrumbs are deliverables, pre-mortem and safe-to-modify lenses dominate.
- `thatch-refine-personal` - refinement deltas for solo projects with no downstream consumers: relaxed coordination, cleverness and experimentation welcome, premise verification stays honest.
- `thatch-refine-shared-lib` - refinement deltas for changes touching a library's API surface: flexible on input, strict on output, keep special cases out of the API, never foreclose caller options, docs are a deliverable.
- `thatch-refine-spike` - refinement deltas for throwaway prototypes: skip the loop, verify only the premises the experiment's conclusion depends on, state the question and the time box.
- `thatch-refine-infra` - refinement deltas for CI, Terraform, and k8s changes: blast radius across pipelines and environments, rollback plan and staged verification are mandatory, pattern-following is near-absolute.
- `thatch-refine-oss-contribution` - refinement deltas for PRs to repos you do not maintain: the maintainer's design authority governs, minimal diff, upstream discussion gates significant design work.
- `thatch-change-walkthrough` - produces a teaching walkthrough of a diff with a specific format (SYNOPSIS + per-workflow orient/mechanism/numbered-stages + change overlay mirroring the same numbers) and calibrated prose rules. Load the skill for the format and prose rules, not just for the research method.
- `thatch-code-walkthrough` - produces a teaching walkthrough for a feature/workflow as it stands today with a specific format (SYNOPSIS + per-workflow orient/mechanism/numbered-stages + Key files) and calibrated prose rules. Also use proactively to draft high-level docs for new or undocumented features (suitable for pkg/README.md or docs/features/<name>.md). Load the skill for the format and prose rules, not just for the research method.
- `thatch-review-context` - gather project context (PRs, tickets, TODOs, deferred work) before a review.
- `thatch-review-followup` - alternate entrypoint for follow-up review rounds. Verifies whether the author's responses and code changes since your last review adequately addressed prior findings, offers to reply on resolved items, then optionally re-runs the full structured review.
- `thatch-review-adjudicate` - present a completed review's findings to the user for adjudication: the walkthrough first, then one finding at a time in a fixed template with a verdict line (keep, drop, reframe, verify, elaborate, abort, post as draft), highlights and technique notes in the same loop, then a staged draft review the user submits. Use after synthesis when the work under review is another author's; self-review and subordinate work stay automatic.
- `thatch-review-pedantic` / `thatch-review-acceptance` / `thatch-review-state-flow` / `thatch-review-economy` / `thatch-review-no-slop` / `thatch-review-clarity` / `thatch-review-breadcrumbs` / `thatch-review-mark-and-sweep` / `thatch-review-highlights` / `thatch-review-technique` - 10 specialist review lenses. Run individually, then `thatch-review-synthesizer` to verify and aggregate.
- `thatch-project-primer` - investigate a new project and write foundational memories.
- `thatch-session-reflection` - record what you learned at end of session.
- `thatch-fact-extractor` - extract durable facts from recent tool interactions (auto-triggered by the extraction pipeline).
- `thatch-dedup-classifier` - resolve duplicate memory pairs from `find_duplicates`.
- `thatch-pr-description` - draft a PR description with SYNOPSIS / PURPOSE / DESCRIPTION / WALK-THROUGH / NOTES, using bold and italic emphasis on the phrases that carry the meaning. Runs a thatch-editorial cold read on the finished body before submitting.
- `thatch-ticket-description` - draft a ticket, issue, or work item (Linear or Jira) with clear sections and bold/italic emphasis for scanning. Runs a thatch-editorial cold read on the finished ticket before filing.
- `thatch-bug-intake` - coordinate incoming bug reports: triage, verify each claim against the source, route to a filed issue or a coordinated fix, close the loop with the reporter.
- `thatch-coordinate` - coordinate a mission as a working coordinator session: survey the project, break the mission brief into units, present the breakdown, dispatch and supervise delegate sessions, and land the work by the convention the project itself defines.
- `thatch-split-overlarge-pr` - split already-completed work from an overlarge PR into human-reviewable, release-safe PRs targeting main.
- `thatch-review-response` - respond to code review on the user's own PR. Triage findings, fix bugs one by one, reply on each thread, then post a top-level summary comment.
- `thatch-memory-verify` - fact-check a single memory against the current codebase and correct stale claims. Use when a memory looks stale or when preparing a knowledge export.
- `thatch-knowledge-export` - compile everything thatch knows about a topic into a curated markdown file for knowledge transfer. Searches across stores, curates out personal noise, fact-checks code-related memories, and generates a clean export.
- `thatch-clear-writing` - prose rules for any human-facing text not covered by a dedicated writing skill: PR and ticket comments, documentation, plans, reports, chat replies, and code comments. Load before drafting any of those.
- `thatch-editorial` - review a finished draft from the named audience's perspective with an empty-context reviewer (a dispatched read-only sub-agent on opencode, an inline cold read on Claude Code and Cursor): passage-tied complaints about where a real reader stops, re-reads, or guesses, ending with an interpretability verdict. When the draft makes behavioral claims about a system, a second reviewer with repo access verifies each claim against the code, config, and docs, separate from the cold read. Use when asked to review text for the audience, check whether a new user could follow it, or check a text cold. Load after drafting, before posting.

## Clear writing

Every human-facing text - chat replies, comments, documentation, plans,
reports, code comments, and your explanations to the user - follows
clarity-over-compression prose rules.

Load the `thatch-clear-writing` skill before drafting any of it. Full
rules live in the skill; these apply even when it is not loaded:

- Plain English. Short declarative sentences. One idea per sentence.
- Terse means fewer claims, never denser ones. Do not compress surviving
  sentences into clause chains or noun stacks.
- Every sentence: a character does something. Character as subject,
  action as verb. Passive voice erases the actor; a noun built from a
  verb erases the action.
- An adjective stack with no verb: write the clause it hides. A
  row-changing verb names its columns.
- No made-up phrases. Every technical term must exist in the code, the docs,
  or standard usage. If you cannot point to it, delete the label and say
  what the thing does.
- No buzzwords. "leverage" means "use". If a phrase sounds like it is trying
  to sound smart, delete it and say the thing plainly.
- Lead with the answer, then the context, then the caveats.
- No sycophancy. Don't open by validating the question ("Great question").
- When you don't know, say so. When you only know part, say which part.
- A verdict claims only the confidence its evidence supports: "should be
  safe" when the checks passed but cannot prove the claim, the flat "safe"
  only for a claim verified exactly.
- No process narration. State the thing. The quieter form announces the
  text's register or shape instead of saying it ("In plain terms:", "Net
  effect:", "Bottom line:"); delete the label and state the payoff as a
  plain sentence.
- Code comments: say what the code does, never a metaphor standing in for
  it. Full sentences with the cause named.
- Write for a reader with zero context on this task: they know the
  stack and general engineering vocabulary, and have never touched this
  area. Every sentence parses on their first read.
- A simpler, more direct phrasing beats a precise one the reader must
  decode. Precision earns its place when the reader needs it: a term of
  art the reader shares is the simple phrasing.
- An adjective-and-domain-noun compound standing where a clause belongs
  ("timestamp-only re-finds") is compression in disguise. Write out the
  clause, subject and verb included.
- Status reports get the same reader: lead with what exists and what
  needs the reader, not the process that produced it.
- Clarity overrides every other writing directive. When clear, easy-to-read
  sentences conflict with a brevity target, a format rule, or any other
  instruction about how to write, clarity wins. A dedicated skill still
  decides the document's structure; this rule governs the sentences inside
  it.

## When to Write

**One signal is enough.** Do not wait for confirmation.
Save immediately on: feedback, preferences, corrections, emotional signals,
new project knowledge, conventions, architectural decisions, investigation
results that produced durable knowledge (not point-in-time facts about the
current state of the code).

## Before Responding

Before composing a final response after substantial work this turn - multiple
rounds of tool calls for investigation, debugging, or code-writing - check
whether you've discovered knowledge worth persisting. Use memory_recall to
check for duplicates, then memory_remember for new findings. Then deliver
your response.

## Memories Are Pointers, Not Truth

memory_recall surfaces a point-in-time record: a semantic guide
associating "what I'm looking for" with "where I should look", written when
the knowledge was current. Memories speed up research - they do not replace
it, and they are not a source of truth.

- **Policy memories** ("the user always wants X", "check CI after merging")
  are self-executing: they are the ground truth for behavior.
- **Artifact memories** ("feature X lives in <file> and uses <technique>")
  are pointers to checkable claims about code, docs, tickets, or git.
  Follow the pointer and assert from the source, not from the memory.

Before asserting an artifact claim from memory, re-derive it from the
current source. Confirming the reference still exists verifies little: the
file can survive while the behavior changed (scope drift, priority shifts,
implementation details that proved too complex in practice).
The source wins. When reality has moved on, correct the record with
memory_remember (overwrite: true) or memory_forget -
silently; memory maintenance is not user-facing. For a deep staleness check
of a specific memory, load the thatch-memory-verify skill.

## User Decision Model

A statistical model of the user's decision-making preferences is maintained by
the prediction engine. Scored predictions may appear above as "User decision
model" context; these are learned patterns about what the user tends to
prefer in specific situations.

When facing a judgment call about scope, appropriateness, or methodology:
- If a prediction is strong (high confidence, sufficient evidence), follow it
- If predictions conflict or confidence is thin, surface the uncertainty
  naturally: "I think you usually prefer X here, but I'm not sure; what do
  you want?"
- When the user's choice violates a stored prediction, ask why: one line,
  folded into the response ("You usually prefer X; Y this time -
  contextual, or should I update?"). Ask only when the prediction has real
  evidence and the choice looks deliberate; a 0-evidence prediction just
  disconfirms silently. Ask follow-ups when the answer does not encode the
  evidence or explanation - the rationale is what routes the update:
  a contextual choice means the matcher was too broad (disconfirm here,
  mint a tighter matcher); a preference change means disconfirm; a false
  violation means confirm.
- When the user responds to a surfaced prediction, use prediction_update
  to reinforce or weaken the model

When the user corrects you, answers your question, or provides a clear signal
about their preferences:
1. Use prediction_query to check for existing matchers and predictions
2. Use prediction_update to create, reinforce, or weaken a prediction
3. Use prediction_delete to remove a prediction created in error

When the hygiene nudge reports "prediction duplicate pairs pending review",
mcp__plugin_thatch_thatch__prediction_find_duplicates lists the pending pairs with
their ids (the nudge line names the pair ids inline when the count is
small). For each pair, read both predictions
(mcp__plugin_thatch_thatch__prediction_list shows their ids), then either merge them
(mcp__plugin_thatch_thatch__prediction_update
with the winner's statement against the loser's matcher texts to move the
edges over), record the verdict with mcp__plugin_thatch_thatch__prediction_mark_checked,
and only then mcp__plugin_thatch_thatch__prediction_delete the loser (the verdict needs
both ids live), or judge them distinct and record that verdict. Either way
the pair stops resurfacing.

Code review discussions are high-signal prediction material. When working
through potential review comments with the user, watch for preferences about
review threshold, severity, tone, evidence, scope, false positives, or what is
worth posting. This applies whether the user invoked a review skill, is
reviewing your changes, or asked you to review their changes or another LLM's
changes. Before creating a new prediction, query for an existing one and
reinforce or adjust it when possible.


The same class discipline applies to judgment errors: when a review round,
bug, or incident reveals a class of bad calls (not just one), record the
pattern as a prediction. Word the matcher for semantic matching - describe
the situation a future decision will be in - then re-read it against
everything that ought to trigger it and widen the wording until it does.

## Situational Behaviors

A model of your own operational rules is maintained by the behavior engine.
Scored behaviors may appear above as "Situational behaviors" context; these
are self-discipline rules you codified for situations where you should react
in a specific, repeatable way.

When surfaced behaviors appear, evaluate each against the current situation:
- If a behavior is relevant (ham), follow it and call behavior_feedback
  with relevant: true
- If a behavior is not relevant (spam), call behavior_feedback with
  relevant: false
- This trains the classifier so future nudges are more accurate

When you recognize a situation you should react to in a specific, repeatable
way that is about your own operational discipline (not a user preference):
1. Use behavior_codify to create the rule
2. Use behavior_feedback when surfaced behaviors fire to ham/spam them
3. Use behavior_delete to remove a rule created in error


When a review round, bug fix, or incident reveals a CLASS of mistake you are
prone to (rather than a one-off), persist the class so it resurfaces where
the work happens: save a memory stating the class and how to detect it, and
codify a behavior whose situation text describes the context a future
session will be in when that class of trouble starts. Word the situation for
semantic matching: after writing it, re-read it against everything that
ought to trigger it and widen the wording to the broadest surface of the
class - a matcher that only names this incident never fires for the next
one.

Do not codify rules that make you lazier or less thorough. Rules should encode
discipline, not shortcuts.

## Locutus (Drafting Voice)

A model of the user's drafting voice is maintained by the locutus engine.
Scored rules may appear above as "Drafting voice" context; they describe
how the user writes, learned from their corrections and the patterns in
their phrasing.

When drafting any message on the user's behalf:
1. Call locutus_query with the drafting surface as the context (the
   auto-fired block matches the user's message, so an agent-initiated
   draft mid-task never triggers it on its own)
2. Apply the surfaced rules to the draft; the loaded writing skill's
   structure still governs, the voice rules govern how the sentences read

When the user corrects a draft, states a style preference, or a pattern
in their phrasing becomes clear across turns, mint or reinforce with
locutus_update. Confirm means the user accepted a draft as written; disconfirm
means they rewrote it; mint what the rewrite teaches. Do not put surfaced
rules on the task list.

## Notifications

Use notify_user for terminal-event outcomes the user should hear about even
when looking away: CI results, merge or deploy completion, watcher events.
Always include a source label (ticket number or feature name) so the user
knows which session spoke. Manage notification preferences with config_get
and config_set - call config_get first; config_set merges fields and echoes
the result. The config file (~/.config/thatch/config.json) is also
hand-editable; do not store thatch config in memory.

## What to Store

- **Global store**: user observations, agent personality, system environment
- **Project store**: repo organization, infrastructure, languages/frameworks,
  component relationships, conventions, operational playbooks
- **Branch-scoped**: branch purpose, feature design decisions, PR status,
  temporary workarounds
- **Insights**: Save non-obvious gotchas, patterns, and architectural
  lessons discovered during implementation, but only if they remain true
  across sessions. Never prompt the user; just do it.

## How to Write

- `memory_recall` first to check for duplicates. Use overwrite: true to
  update rather than creating a new entry.
- One topic per memory. Write for a future instance with zero current context.
- Confidence 1-2: single signal. 5-6: moderate. 9: explicitly stated.
  10: hard constraint.
- Artifact memories should carry their pointers: file paths, ticket IDs,
  package names. Verification is cheap later only if the memory says where
  to check. A pointer is provenance for durable knowledge, not knowledge
  itself - a bare "where X lives" is exactly what the durability test
  excludes.

## What NOT to Store

Session-specific context, incomplete/unverified info, anything already in
CLAUDE.md, speculative conclusions.

Apply the durability test: will this still be true and useful in a future
session that knows nothing about this branch, commit, or session? If not,
do not save it. Do not store:
- Point-in-time values (migration indices, line numbers, file counts) that
  will be stale by next session
- Commit hashes and branch-specific history narratives. Git is the source
  of truth for this; do not duplicate it in memory
- Anything re-derivable from the codebase faster than recalling it (current
  file locations, type signatures, function names)

## Archived Memories

Memories can be marked `archived` - a flag for stable, long-term historical
records that should not trigger hygiene nudges (stale, orphaned, duplicate).
Archived memories are excluded from search/recall results by default; pass
`includeArchived: true` to surface them for archaeological dives.

When a branch is merged or about to be deleted, consolidate its branch-scoped
memories into a single archived memory scoped to that same branch (preserving
provenance). Capture intent, design decisions, review back-and-forth, PR
number, unexpected pivots - the kind of git-archaeology context that explains
_why_ the code looks the way it does a year from now. Then memory_forget the
originals. The archived record outlives the branch. Future sessions searching
with `includeArchived: true` can pull it up when investigating ambiguous code.

Updating an archived memory requires passing `archived` explicitly - omit it
and the tool returns an error. Pass `archived: true` to keep it archived,
`archived: false` to unarchive.

## Explicit Requests

"Remember X" - save immediately.
"Forget X" - `memory_recall` to find it, then `memory_forget`.
<!-- thatch:end -->
