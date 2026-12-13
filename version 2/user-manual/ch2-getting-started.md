# Chapter 2 — Getting started

> **In plain terms.** Your first conversation sets the tone. Open a session on your project's connection, introduce yourself and your goal, and expect questions before plans. The Chief of Staff will not start anything during this conversation — and that is correct behavior, not shyness.

## Opening your first session

1. **Open the Hermes Desktop** and look at the **Sessions** sidebar. You will see an entry named after your project — that name was chosen when your connection was set up (one name per project; the sidebar is how you tell projects apart).
2. **Open a session on that entry.** You are now chatting with your project's Chief of Staff.
3. **Say hello and say what you're here for.** A good opening message states who you are, what you're working on, and what you want out of this session. For example:

   > "I'm the business analyst for themeridian account project. I need to produce the first draft of the business requirements for the customer-onboarding work. Today I'd like to start with research on our current process so the requirements are grounded."

   You do not need special words. Ordinary professional language works.

## What to expect from the first exchange

The Chief of Staff will do some combination of the following, in this spirit:

- **Ask clarifying questions.** If your request can be read two ways, it asks — exact, specific questions, not vague ones. Answer them plainly. This question-asking is the system working correctly.
- **Describe the shape of the work.** Before any plan exists, it will outline how it intends to approach the request: what it would research, what it would draft, what it would need from you.
- **Propose a plan — and stop.** At some point the conversation produces a concrete, itemized plan published to your project's plan of record, and the Chief of Staff waits. Nothing is running. It is your turn.

That stop is the single most important behavior in the system, and it is worth naming now: **the Chief of Staff never mistakes enthusiasm for permission.** If you keep chatting after a plan exists — asking follow-ups, exploring alternatives, thinking out loud — nothing is submitted. Only an explicit approval (Chapter 3) puts work in motion.

## Things you can ask at any time

Beyond work requests, the Chief of Staff will answer questions about itself and its working rules. Useful ones for a first session:

- "What can you do for me in this project?"
- "Walk me through what happens after I approve a plan."
- "Where will the results of the work live?"
- "What do you need from me to do this well?"

## A note on your first real request

Start smaller than your ultimate ambition. A first request like "summarize the current state of X and list the three decisions it affects" teaches you the rhythm — request, plan, approve, report — in one short cycle, before you hand the system anything large. Large work is welcome later; it is decomposed into many small approved pieces anyway.

## A note on how your project is set up

One thing worth knowing about what happened before your first session: when
your project was onboarded, it declared its own build and test toolchain —
the exact language versions it uses, pinned precisely, and the exact
commands for linting, building, and testing its work. The base worker
image that writes code stays language-agnostic; your project's declared
toolchain is added on top of it, just for your project. This matters to you
in one practical way: when a worker produces code for your project, the
system runs your project's own build and tests against it before anything
is pushed onward — and if the build or the tests fail, the task stops right
there. Work that cannot build or pass its tests never reaches you or anyone
else to review.

## If the session seems dead

If chat does not respond, or the session behaves oddly, the first resort is always the **Test** button on the connection (Settings → Gateways → your project → Test). It should read **Reachable**. If it does not, this is a connection matter for [Chapter 7](ch7-when-something-feels-off.md) — and likely for the person who deployed the system, not for you.

---

_Next: _[_Chapter 3 — How work happens_](ch3-how-work-happens.md)_, the cycle you just glimpsed, explained._
