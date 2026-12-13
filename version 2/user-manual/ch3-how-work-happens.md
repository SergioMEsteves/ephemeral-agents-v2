# Chapter 3 — How work happens

> **In plain terms.** Every piece of work follows the same fixed journey: you ask, the Chief of Staff proposes an itemized plan, you review the plan and approve it, the approved pieces are carried out one at a time by short-lived workers, and reports come back to you. Nothing can skip a step — and only you can press the "go" button.

## The five steps

![How work happens — the five-station journey: your request, the plan, your approval at the one gate, the work, and the report that closes it](../../assets/ephemeral-agents-v2-the-cards-journey-user-edition.png)

*The whole system in one picture, and the map for this chapter. Your
request opens the journey; the Chief of Staff turns it into a concrete,
itemized plan; your approval is the seal that pins one exact version;
and only then does the work pass through the single gate — the one
opening in the wall — carried out by workers who do their one job and
leave. The work counts as finished when the report arrives, never
before. Accuracy note: the render stylizes the machinery — the "gateway"
in the picture is the wall's one gate (the system's front door, Chapter
6), and the workers' conveyor is a metaphor for one-at-a-time execution.
The dashed arrow matters most: chat alone, however enthusiastic, never
starts work.*

### 1. You ask

You describe what you need in the Desktop chat, in ordinary language. At this moment nothing has been scheduled, submitted, or started — there is nothing to start yet. A request is a conversation opener, not an order.

### 2. The Chief of Staff plans

It breaks your request into **work packages** — each one a single, concrete job for one specialist: what is to be done, by which kind of worker, in what order, and how urgent it is. Packages that depend on other packages are sequenced. It publishes the complete plan to the **plan of record** — the work-tracking list where your organization keeps planned work.

### 3. You review — in the plan, not in chat

The plan sits in the tracker as a list of concrete items you can read one by one. This is deliberate. A list is hard to approve without reading; a flowing chat is easy to nod along with. Take the review seriously: this is the moment you are deciding what will happen.

Three responses are possible at this step:

- **Approve.** You say yes to that list, as written. See step 4.
- **Request changes.** The Chief of Staff produces a **new version** of the plan. The old version is void — it can never be submitted, even by accident. What you approved is always a specific version.
- **Ask questions first.** "Why is package 3 before package 2?" is a fair question, and asking it costs nothing.

![The lifecycle of an approval in four panels: a revised plan is posted, you read it in the list, you approve this version with the seal, and every other version is void](../../assets/ephemeral-agents-v2-approval-plan-zoom-in.png)

*The moment of approval, in four snapshots. The plan is posted as a
versioned list; you read it where plans live — the list, not the chat;
your "yes" is sealed onto one exact version; and every other version is
crumpled and stamped void, unable to ever be submitted. The strip at the
bottom is the rule to carry: your "yes" attaches to one exact version —
change the plan and the old yes is void. Accuracy note: the wax seal and
stamp are a metaphor for what the deployed system realizes as a
version-pinned approval and its recorded fingerprint.*

### 4. You approve — and work begins

Approval is the only "go" button in the system. When you approve:

- Your approval is recorded _before_ anything is submitted, so your "yes" survives even if a machine fails in the same second.
- The approved, ready-to-run pieces are submitted, one at a time, through the system's front door — where a strict checker (a plain program, not an AI) verifies each package against fixed rules before allowing it to proceed. Nothing reaches the workers except through that door.
- Each piece is pinned with a **fingerprint** computed from its exact text, so what runs is provably what was approved — it cannot be silently swapped between attempts. (Stated honestly: the fingerprint proves the work was not altered in transit; the approval loop itself is what prevents unapproved work. Chapter 6 covers what this means for you.)

### 5. Workers run; reports come home

![Report = the receipt — the worker hands its report to the system's record and leaves; the record, not the worker, stamps the card REPORTED; a worker cannot close its own card, and no report is never quietly closed](../../assets/ephemeral-agents-v2-the-receipt.png)

*Why a report — not the worker — closes the work. The worker finishes
its one task, hands its report to the system's record, and leaves;
the card flips to "reported" only when the report arrives through that
record. The crossed-out path below is just as important: a worker can
never stamp its own card, and if no report ever comes, the item is
surfaced to you as unresolved — never quietly closed. Accuracy note:
the checkpoint arch is a metaphor for the system's verification
pipeline; "REPORTED" is the card's final state.*

For each approved package, a **worker** is created — a specialist built for that one job. It does the work, writes its report, and ceases to exist. It holds no ongoing access, keeps nothing, and cannot start anything else.

The Chief of Staff collects the reports, rolls the results up, and gives you **one human answer**: what was done, what was produced, and where each result lives. A piece of work counts as done only when its report has arrived. If a report never arrives — a task ran too long, a worker failed mid-job — you are told it failed, with the last known state. **Silence is never taken for success**, and no card is ever quietly closed.

## What this looks like in time

Small approved work can complete in minutes. A plan with many sequential packages runs over hours, and you do not need to watch it: work proceeds package by package without further input from you _within the plan you approved_. You are free to close the Desktop; the reports accumulate and the Chief of Staff will roll them up for you.

What you will _not_ see is work beyond the approved plan. If, mid-run, the situation changes and a different piece of work is needed, the Chief of Staff comes back to you with a new proposal rather than expanding its own mandate.

## One desk per domain

If your company runs more than one kind of work — say business, engineering, and legal — each kind of work can have **its own Chief of Staff**: its own coordinator, with its own Desktop chat, who plans and approves work only for that domain.

![One desk per domain, one shared workshop — each domain has its own Chief of Staff, all work is built in the same ephemeral workshop, and each report returns only to the desk that issued it](../../assets/one-desk-per-domain.jpg)

*The multi-domain picture. Left: one desk per domain, each with its own
Chief of Staff and its own human decision-maker. Center: every desk
sends approved work orders to the same shared workshop — the pool of
short-lived workers, built fresh for each job and erased after. Right:
every report is addressed — it returns only to the desk that issued the
work, so desks never see each other's results. Whether your company
runs one desk or many, your experience is the same: you talk to your
own desk's Chief of Staff, and it answers.*

## The journey in one line each

| Step    | Who acts     | The rule                                            |
| ------- | ------------ | --------------------------------------------------- |
| Ask     | You          | Chat starts nothing.                                |
| Plan    | The CoS      | The full plan goes to the plan of record.           |
| Review  | You          | Read the list; approve, change it, or question it.  |
| Approve | You          | The only "go" button; pinned to a specific version. |
| Work    | The workers  | One job each, then they vanish.                     |
| Report  | The pipeline | The report — not the worker — closes the work.      |

---

_Next: _[_Chapter 4 — Asking for what you want_](ch4-asking-for-what-you-want.md)_, how to make steps 1–3 go well._
