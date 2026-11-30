# How inbox_triage sorts this Mac's unread (zsh/bin/inbox_triage, docs/himalaya.md "Triage")

One rule per line, in plain words; they come before Claude's own judgement. Each says what kind of message gets
which suggestion: read (nothing to do), task (something to do) or decide (look at it yourself). Name senders,
channels or subjects as you'd tell a person. Times you overrule a suggestion in nvim teach it too, without a
rule (overrides.log).

- Newsletters, marketing, receipts, shipping and delivery notices: read.
- CI results that passed, bot status messages, calendar acceptances: read.
- A failed CI run or deploy on a project of mine: task.
- Anything from a tax office, a bank, an insurer or a landlord: decide.
- A direct question to me from a person, in a DM or with a mention: task.
