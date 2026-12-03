# Chapter 7 — When something feels off

> **In plain terms.** Most problems reduce to one of four kinds: the result isn't what you wanted, the work seems stuck, the connection is down, or something looks wrong in the plan. Each has a short, known response. None of them requires technical skill from you — and one rule covers all of them: **when in doubt, stop and ask.**

## The result isn't what you wanted

The most common "problem," and usually not a problem at all — it is iteration, which Chapter 4 covers. The short version:

1. Name what is wrong _concretely_ ("section 2 uses last year's figures" — not "this seems off").
2. Ask for the revision as a new request that builds on the existing result in the library.
3. If the miss was in the _plan_ rather than the _execution_, treat it as a plan correction: the old version is void, and you approve the revised one.

If the same kind of miss happens twice, stop and diagnose the request, not the result. Recurring misses almost always trace to a boundary that was never stated (Chapter 4's four ingredients).

## The work seems stuck

Work can legitimately take hours when a plan has many sequential packages. Before assuming a stall:

1. **Ask for state.** "Where does everything stand right now?" The Chief of Staff answers from the plan of record and the reports — not from memory — so the answer is the system's truth, not a guess.
2. **Check the expected shape.** A plan with five sequential packages is five waits, not one. If you approved a long chain, patience is often the correct response.
3. **Ask about the specific item.** "Package 3 was submitted two hours ago — has its report arrived?" If the answer is that the report is overdue, the system's own rule takes over: the item will be surfaced to you as failed or unresolved, never quietly closed. You do not have to police this; the system does.

A genuinely stuck item ends one of two ways: a report arrives late, or the item is surfaced to you as failed with its last known state. There is no third outcome where it disappears silently.

## The connection is down

![Testing your connection — a schematic settings panel with the Test button on your project's connection row, fanning out to the three possible outcomes: Reachable, Timeout/unreachable, and Unauthorized](../../assets/ephemeral-agents-v2-connection-test-panel.png)

*The one technical surface you may ever need to touch. Run the **Test**
button on your project's connection row; one of the three outcomes on
the right tells you what to do next — and only the first one is yours
to act on. (Schematic, as the panel itself says: your screens may look
slightly different.)*

If chat will not respond, or sessions behave oddly:

1. **Run the Test.** Settings → Gateways → your project → **Test**.
   - **Reachable** — the link is fine; reopen the session. After any restart on either side, a Test followed by reopening the session resolves most oddness.
   - **Timeout / unreachable** — the service on the project's machine is down or unreachable. This is not something you can fix from the Desktop; contact the person who deployed the system and tell them the connection test fails as unreachable.
   - **401 / unauthorized** — the stored access key no longer matches the one the service is running (it was likely rotated). Same escalation: the deployment person re-stages the key and you re-paste it into the connection.
1. **Do not retry rapidly or re-add the connection from scratch.** Retrying in a loop changes nothing; deleting the connection loses nothing important (it is re-addable in a minute) but rarely helps — the cause is almost always on the machine side or the key, not in your entry.

Anything past "Test says Reachable" belongs to the person who deployed the system. That is the correct division of labor, not an avoidance: your tools end at the Test button, and Chapter 7 of the _technical_ book exists for whoever holds the other end.

**If the Chief of Staff itself is unreachable:** your work is not lost.
Anything already approved is saved and will be waiting; anything already
being worked on finishes on its own. Nothing new starts until the system is
back — that is the system protecting you, not losing your work. You can run
the connection check yourself (it needs no special access and just reports
what it can reach), and when the Chief of Staff returns it will confirm
everything resumed. If the machine itself is down rather than the service,
that is a call or message to whoever installed your system — the report of
what you could and couldn't reach is exactly what they will ask for.

## Something looks wrong in the plan

Plans are where you have the most leverage, so trust your discomfort:

- **A package you don't understand** — ask. "What exactly does package 4 do?" is always a fair question, and the answer should be concrete. Vague answers about vague packages are a reason to revise the plan, not to approve hopefully.
- **A sequence that seems wrong** — say so before approving. Ordering is cheap to change at plan time and expensive after.
- **Scope creep** — a plan that quietly includes work you never asked for. Cross it out by requesting revision; approve only what you asked for.
- **Missing acceptance criteria** — if you cannot tell from the plan how "done" will be judged, add that expectation before approving.

An approved-but-wrong plan costs a full cycle to unwind. A questioned plan costs one message.

## The emergency exit

![The stop lever — one bold red lever that works from any state; the conversation pauses, work in transit halts at the lever's reach, and the library stands untouched with everything already finished](../../assets/ephemeral-agents-v2-the-stop-lever.png)

*One instruction overrides everything: **"Stop. Do not submit anything
further."** It works at any moment, in any state, and the system is
built to honor it — nothing in flight beyond the currently approved and
submitted packages continues, and nothing new is submitted. The picture
shows why stopping is safe: the halted conveyor, the paused
conversation — and the library, untouched, holding everything already
finished. After a stop, you and the Chief of Staff figure out the next
plan together, from the current state, with nothing hidden.*

There is no scenario in which stopping costs you work: everything already completed is in the library, and everything already recorded is in the plan of record. Stop first; reconstruct second.

## What happens if a report never arrives

If a report is long overdue — past the point where Chapter 4's patience
rule can explain it — here is what the system does, and what you do:

- **The system itself may be running degraded.** A machine it depends on
  may be briefly down; in that state work in flight finishes, but new
  work cannot start. This is a designed state, not a mystery.
- **Tell the Chief of Staff.** One sentence is enough: "Package 3's
  report never arrived." The CoS is built to surface infrastructure
  problems rather than paper over them, and it will tell you whether
  the work is retrying or genuinely stalled.
- **Work resumes automatically.** The machines heal themselves — they
  restart their own services and recover from crashes and reboots
  without anyone's help. Most of these episodes end on their own, and
  the delayed report arrives.
- **You never touch a VM.** There is nothing behind the scenes for you
  to fix, restart, or check. If the stall persists after the Chief of
  Staff has confirmed it is infrastructure, escalate to the person who
  deployed the system — that is the next section's rule, and it is the
  only case where "a report never arrived" becomes their call.

## When to escalate to a human

Contact the person who deployed the system when:

- The connection test fails in any mode and a restart of the Desktop does not clear it.
- The Chief of Staff itself tells you something is wrong with the machinery (it is built to surface infrastructure problems rather than paper over them).
- Work items repeatedly end as "failed" with no recoverable state — that pattern usually indicates a deployment-side issue, not a request-side one.

Everything else — requests, plans, approvals, revisions, reports — is yours to manage with this manual.

---

_Return to: _[_README_](README.md)_ for the reading map._
