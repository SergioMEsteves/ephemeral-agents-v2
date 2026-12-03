# Special 6 — Your requirements, your standard, your quality

> **In plain terms.** The system will read your business requirements in
> whatever format your organization writes them, and it will write
> specifications back in the same house style — if you tell it what that
> style is. But it will never tell you whether a requirement is *good*.
> That judgment is yours. This piece explains the split, why it is
> deliberate, and the one chain the system does enforce no matter what
> format you choose.

## Different companies, different shapes

No two organizations write requirements the same way. One writes PRD-style
documents with user stories; another uses a business-analyst template with
numbered requirements and a sign-off matrix; a legal office works in
obligations and filings; a research group in hypotheses and methods. A
platform that hard-codes one of these shapes would fit one company and
frustrate everyone else — both when it *reads* your documents and when it
*writes* new ones for you.

So the system takes your shape instead of imposing its own. Your project's
manifest (`project.yaml`) carries one optional line:

```
requirements_standard: standards/requirements-convention.md
```

That points at a document **you** write and upload — your template, your
section order, your naming, your definition of done for a requirement. The
Chief of Staff reads it when classifying what you upload, and the
requirement-writing agents follow it when they draft specifications for
you. If you never declare one, the built-in scaffold shape applies: a
simple, universal layout that works for any domain. The default is a
default, not a mandate.

## The garbage-in line

Here is the rule, stated plainly because it matters:

> **The system does not judge whether your requirements are good. That is
> your organization's job.**

The platform follows your standard and executes what it is given,
faithfully. If a requirement is vague, the work built on it will be vague.
If the acceptance criteria are missing, nobody — human or agent — can prove
the result right. That is not a defect; it is how every tool that works
from instructions has always worked. *Garbage in, garbage out* is designed
behavior here, and it is why the responsibility for requirement quality
stays with the organization that supplies them.

The agents who *refine* requirements (closing ambiguities, sharpening
acceptance criteria) are still just proposing work. Their improved drafts
come back to you through the normal review-and-approve flow. Nothing they
produce is accepted, and nothing is rejected, without a human decision.

## The one chain the system does enforce

Format is yours. Quality is yours. But one thing is always the system's:
**traceability**. Every business requirement carries a reference, every
specification points back to the requirement it serves, every work package
points to its specification, and the verification evidence and the
deliverable complete the chain (kept in `requirements/traceability.md`).

This is plumbing, not judgment. The system does not care what your
requirement *says* — it cares that work is never done *unlinked*: no
orphan specifications, no work packages nobody can trace to a requirement,
no deliverables that appear from nowhere. The chain may be rendered in
your own format if your standard says so, but it must stay complete. That
is what makes a legal project as auditable as a coding one, in any
format, in any industry.

## What this means day to day

| | Who owns it |
| :-- | :-- |
| What format your requirements follow | **Your organization** — supply the standard, declare it in the manifest |
| Whether a requirement or specification is good | **Your organization** — the system never grades it |
| Improving a weak requirement | Your agents propose, you approve |
| The traceability chain (nothing unlinked) | **The system** — always enforced, in every format |

The practical habit that follows: before pointing the system at a big
body of work, invest a little in the requirements you feed it — and in
the one-page standard that describes how your organization writes them.
The system will meet you there, and everything downstream inherits the
quality you put in.
