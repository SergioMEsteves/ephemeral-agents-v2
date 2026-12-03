# Chapter 6 — Staying in charge

> **In plain terms.** Everything reassuring in this manual — plans before work, approval before submission, reports before closure — is not a policy the assistant follows on its best behavior. It is built into the wiring. This chapter states, plainly, what the system will never do without you, and what you can rely on when something goes wrong.

## What the system will never do without you

These are structural guarantees, not courtesies:

1. **It will never start work from conversation.** You can chat for hours — exploring, agreeing, imagining — and nothing will be submitted. Work begins only through the approval flow. The assistant's own workspace cannot start work even if it wanted to; the ability simply is not wired to it.
2. **It will never submit something you did not approve.** The system is tested, at every build gate, on the negative case: an unapproved proposal must produce _zero_ submissions. This is verified by the same machinery that verifies the positive case.
3. **It will never guess past your approval.** When its judgment is unsure, it asks you exact, clear questions instead of deciding.
4. **It will never quietly drop or quietly close work.** If a task fails, times out, or its report never arrives, you are told — with the last known state. Silence is never counted as success.
5. **It will never run a changed plan under an old approval.** Change the plan and the old approval is void; a new version needs your new yes.

## What "approved" means — and what it doesn't

Approval is specific: **you read a concrete, itemized plan and said yes to that exact version, before anything was submitted.** Not a vibe, not a nod in chat — a versioned list you can point at.

One honest limit, stated the same way everywhere in this system: the fingerprint attached to each submitted package proves the work was not altered between approval and execution — it cannot _force_ the submitted text to be what you meant. Your review of the plan is the real lock. Which is why Chapter 4's habits matter: read the list.

## What "done" means

A piece of work is done when **its report has arrived** — not when a worker says it finished, and never on a timeout with no news. The report is produced by the system's checking machinery, and it closes the work item. If the machinery cannot confirm what happened, the item comes back to you as unresolved rather than being marked done.

## Where your work lives

![Your project library — a large central cabinet that you open directly, with the Chief of Staff beside it keeping only small sticky-note pointers into it](../../assets/ephemeral-agents-v2-work-library.png)

*The library is the large, solid thing in the middle; the assistant's
notes are the small sticky notes around it — pointers into the library,
not a replacement for it. You reach in and take the work directly. The
strip at the bottom is the sentence to remember: if every sticky note
vanished, all the work would remain.*

All deliverables — documents, drafts, analyses, code — live in your **project library** (the project's repository). The assistant keeps notes _about_ the work in its memory system; those notes are pointers ("what was learned, where the result lives"), not the work itself. The consequence for you is simple: **you always hold the work.** If the assistant's memory were lost tomorrow, every deliverable would still be in the library.

The same principle governs what the system knows about your project: documents live in the library; the memory system stores pointers to them. Nothing important exists only inside the assistant's head.

## The system's honesty about itself

Two design choices worth knowing as a user, because they shape what you can trust:

- **The workers are disposable by design.** Each one does a single job with narrowly scoped access — typically a short-lived, single-purpose credential — and is destroyed afterward. A mistake by one worker cannot spread, and there is no standing army of agents holding access to your project.
- **Every limit is stated, not hidden.** Where the system's protection is an engineering property (the approval wiring), the record says so; where it is a habit (your plan review), the record says that too. You are never asked to trust a claim the design doesn't back.

## Your standing powers

![The five-station journey seen from the "staying in charge" side — the gate opens only from your side](../../assets/ephemeral-agents-v2-the-cards-journey-user-edition.png)

*The journey from Chapter 3, seen from the control side. Everything in
the picture above — the gate, the seal, the report — exists to keep you
in charge of it: the gate opens only to your approval, and the report
is the only stamp that closes the work.*

At any point — mid-plan, mid-run, mid-anything — you can:

- **Stop.** "Stop this work" halts the conversation's course; nothing further is submitted from the current plan.
- **Redirect.** Revise the plan; the old version voids; you approve the new one.
- **Ask for explanation.** "Why did package 2 come back with X?" The Chief of Staff can walk through any decision, package, or report.
- **Ask for state.** "Where does everything stand?" — answered from the plan of record and the reports, not from memory.

---

_Next: _[_Chapter 7 — When something feels off_](ch7-when-something-feels-off.md)_._
