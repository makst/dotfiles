himalaya
===

Mail from the terminal: Gmail and Posteo read and written in nvim, and scripted from the shell, all through the
himalaya CLI.

What it is
---
- **himalaya is the mail tool.** One command per action (`himalaya envelope list`, `message read 42`,
  `message reply 42 --send`), talking to each account over IMAP and SMTP, `--json` on every command; `-a posteo`
  picks an account, the default one answers without it. Scripts, agents (`himalaya mcp`) and nvim all use it,
  so each account is set up and logged in to once.
- **nvim is where you read and write.** `:Mail`, `inbox` in the shell or `;@` opens a mailbox as a list in a
  tab of its own (`;@` lists every account's mailboxes); Enter opens a message in the reader below it, and
  `r`, `a` or `f` open a buffer to write the reply in. `config/nvim/lua/user/himalaya` is a thin layer: every
  list, message and action is a `himalaya --json` command, so nvim shows whatever the CLI sees; it only keeps
  each list's last answer, to show at once the next time ([the cache](#config)). A row starts with a gutter of
  three marks (`•` for unread in bold, `*` flagged, `` (a paperclip) an attachment,
  the last two dim), then the time, the sender and the subject; unread rows are bold. The `•` is orange, the
  colour of a mention in Slack, when a person wrote to your own address and not to a group you are in. A
  person is named as in Slack's list (`Penelope C.`), a company or a product whole (`Northwind Traders…`, without
  the quotes and the `via <group>` mail programs add), an address without a name by where it is from
  (`service@example.com`: `Example`), and mail you sent by who it went to (`to Ada L.`).
  Each sender has two initials in a colour picked from the name, the name in the same colour; a sender
  that only sends (`no-reply`, `notifications`, `service`, `mailer-daemon`, `billing`, `orders`, `news`, also
  with a prefix or suffix) has the whole row dim, its `•` still bold.
  **Mails that belong together are one row.** A thread (mails that answer one another, or share a subject of
  which one is a reply) stands where its newest mail is, with `↳3` at the end of the sender's column; three or
  more mails of one day from a sender that only sends are a run, `×24`, with the words their subjects share
  (`Your invoice … is ready`). The row is unread when any of its mails is, and a key on
  it acts on all of them (`s` stars the newest one only, so it is one task, and marks them all read); `za`
  opens it into a line per mail (`▾24` on the first, `┆` on the others) and folds it again, `zR` / `zM` open /
  fold every one.
  An orange `▲ new since 14:45` line stands under the mail that came since you last opened the list.
  Each day has a bold line with a dim rule above its first
  message, after a blank line (`Today`, `Yesterday`, then `Thu 27 Nov`); in a mailbox where most days have one
  message the day goes in the row instead, after the marks, and is left out where the row above has it.
  The message under the cursor has a green bar in the sign column, the status line shows the mode, the
  mailbox and `● ok`, `refreshing…` or himalaya's last error, and the focused window's bar is in the accent,
  the other one dim. The list's bar says how much it shows, `50 of 58782`, `50 of 304 unread` in a list of
  the unread, then the filters that are on (`from Harbor CI · unread · last 2 weeks`), in the inbox what it
  left out (`24 unread · 41 in Feed, 12 in Paper trail`), and `as of 17:44` while the rows are still the
  last answer. The reader reads like Slack's: the
  subject in bold, then the sender's initials and name
  in its colour with the address and the day and time dim (`Fri 28 Nov 23:10`), then `to` and `cc` dim under
  the name; no block behind them. A thread reads as one, as a Slack thread does: the subject once, then each
  mail under its sender line, oldest first, the older ones folded to their first line of text under
  `┆ 2 earlier · za opens them`, the newest whole. The winbar says the account and mailbox (and `thread, 3
  mails`), and the row's place in the list, `7 of 50`, on the right. A
  sidebar on the left of the tab lists, top to bottom, the *Filters* (switches such as `● unread` and
  `○ starred`, added to whatever list is open), a *Triage* section (what `inbox_triage` left, by group, the
  todo view, and `Waiting`: your mail nobody answered yet), *Set aside* (the inbox's *Feed* and *Paper
  trail*, with how many of each are unread), the *Views* (saved views with a mailbox of their own), the
  *Senders* of the newest inbox
  mail (most mails first; Enter lists one sender's mail grouped by the kind of mail it is) and each account's
  mailboxes with their unread counts, a mailbox below another (Gmail's nested labels, `notifications/jira`)
  indented under it without the part they share, and `[Gmail]/` left out; `,e` shows and hides it. `o` puts a
  section of senders or mailboxes in its next order and `g/` narrows it by text.
- **Writing is a buffer.** It starts with `To`, `Cc`, `Bcc`, `Subject` and `Attach` lines, then the body (a
  reply's quote under it); the bar above it and its status line say which account it goes out from and what
  it is (`gmail · reply to Ada L.`), as Slack's do. `:w` asks Send, Draft or Cancel. himalaya builds the
  message: the encoding, the
  thread's headers, the answered flag and a forward's attachments. It goes out from the account of the list
  you started it in; `,@` outside a list asks which account. Gmail files the sent copy itself, for Posteo
  himalaya saves it to Sent.
- **A message is laid out like a Slack message.** The reader shows a mail's HTML (or its plain text, when it
  has no HTML) under the sender's name, at most 80 columns wide: bold, italic and code drawn without their
  marks, headings bold, list items with `•` and their wrapped lines hanging, code as it is, a link as its
  label underlined in the accent (`gx` opens the one under the cursor, or the nearest on the line). A quoted
  reply sits behind a dim `┃` bar with who wrote it above, dim (`Ada wrote on Thu 27 Nov 18:02`, from the
  "On … wrote:" line), nested quotes behind the one bar; the part that quotes the mail before (a quote that
  starts with that line, or that ends the mail) is folded to one dim line, `┃ quoted text · za`, and `za`
  opens it. A line quoted in the middle of a mail to answer it stays open. pandoc turns the HTML into
  Markdown first, with `config/himalaya/html.lua`: a newsletter's layout tables become plain paragraphs,
  pictures their alt text,
  and tracking pixels and hidden preview lines go. A plain-text mail keeps its lines as its writer broke them
  (signatures, addresses), but joins lines that end in a space (`format=flowed`). The attachments are listed
  dim at the end: `gf` opens them in yazi, `ga` saves them. A resized reader lays the message out again.
  Nothing is loaded from the web; `go` opens the original in the browser.
- **Two config files, merged.** `config/himalaya/config.toml` holds what every Mac shares about each account
  (Gmail's archive, Posteo's sent copy, page size); this Mac's accounts, their addresses and logins and
  which is the default, are in `~/.config/dotfiles/himalaya.toml`, out of the repo. The passwords are in the
  macOS Keychain and himalaya asks `security` for them; an account that signs in with OAuth asks
  [ortie](ortie.md) for a token instead. An account without logins on this Mac is left out.

Once per Mac
---
1. `setup_himalaya`, which `setup_dotfiles` runs: the two links (see [Config](#config)).
2. Gmail: turn on 2-Step Verification, then make an app password (Google Account → Security → App passwords)
   and store it: `security add-generic-password -s himalaya-gmail -a <your address> -w` (it asks for it).
   Where an organisation has turned app passwords off, the account signs in with OAuth instead: set up
   [ortie](ortie.md#once-per-mac), which holds the login, and use the OAuth block in step 4.
3. Posteo: store the account's password the same way, as `himalaya-posteo`. Posteo is read from a local store
   that [neverest](neverest.md) syncs, so set that up first ([Reading from a store](#reading-from-a-store)).
4. In `~/.config/dotfiles/himalaya.toml`, put in the addresses and your name, uncomment the blocks of the
   accounts you use and keep `default = true` on the one to open first.
5. `himalaya -a gmail account check`: `imap: OK` and `smtp: OK`. (A store account has no login to check:
   `neverest account check -a posteo` does it.)
6. Posteo has no archive mailbox at first: `himalaya -a posteo mailbox create Archive`, for `M` to file into
   (on the server: do it before the first sync, while the account still reads IMAP).

Reading mail
---
1. `inbox` in the shell, `:Mail` in nvim (the default account's inbox; `inbox posteo` for another), or `;@` to
   pick any account's mailbox (Gmail's labels are mailboxes too).
2. `j`/`k` and Enter: the message opens below the list; `]]` / `[[` in it go to the next / previous row of
   the list. Opening marks nothing: a message stays unread until you say what was done with it, so unread
   means not handled yet, as in Slack. The row after the one you read is fetched meanwhile, so the next one
   shows at once. On a thread, Enter shows every mail of it in the reader, oldest first: the older ones folded
   to their sender line and first line, the newest whole (on a line of a thread opened with `za`, that mail
   whole too, the cursor on it). The thread shows at once with the mails read before and the others fill in
   as they come. In the reader, `za` on a mail opens or folds it, on `┆ 2 earlier` opens them all, on
   `┃ quoted text · za` opens the quote (and folds it again from inside). `r`, `a`, `f`, `s`, `gf`, `ga` and
   `go` act on the mail under the cursor (above the first, the newest); `e`, `U`, `M` and `dd` on the whole
   thread, as on its row in the list. On a run Enter opens its newest mail; `za` in the list shows the others
   as rows.
3. `e` done: marks it read and leaves it in the mailbox. `s` a task: stars it and marks it read (on a starred
   one: unstars it). `U` not done after all: marks it unread. `M` moves it to another mailbox, the archive
   (Gmail's All Mail) too. `dd` deletes. `e` and `U` only ever mark one way, so a selection of read and unread
   messages doesn't flip. `e` and `s` only mark: the reader keeps
   showing the message and the cursor stays where it is, and `]]` goes on when you want the next one (also
   from a message they took out of an unread list: `]]` shows the one that followed it). The other keys go on
   by themselves: done on the message the reader shows (in the reader, or on its line of the list), the reader
   then shows the next one; done on another row, the cursor goes on to the row below. The
   list and the reader change first and himalaya is asked after, so a key never waits for the server; if it
   fails, the list is read again and the error shown. In the list, `V` selects several messages for the same
   keys, and a folded thread or run counts as all its mails.
   `u` takes the last of these back, ten deep: the flags as they were, a moved or deleted message back in its
   mailbox, and what triage or you kept about it; the message line after each says `u undoes`.
4. `g/` searches the mailbox: `from:alice is:unread date:2w "a phrase"`; an empty search lists
   everything again. The filters that are on in the sidebar stay on top of what you type.

Writing mail
---
1. `,@` (or `c` in the list) for a new message, `r` / `a` / `f` to reply, reply to everyone or forward.
2. Fill in `To:` (several, comma-separated), write the body; one `Attach: <file>` line per attachment. On the
   `To:`, `Cc:` and `Bcc:` lines the menu offers addresses, `Name <address>`, from what nvim already knows of
   the account: the senders the sidebar tallied and the senders and recipients of the mail in the lists that are
   open (a sent mailbox gives your recipients), most mail first, never a no-reply address or your own; Tab steps,
   Enter takes one in place of what you typed after the last comma. Nowhere else in the buffer: the body has none.
3. `:w` and `s` sends it, `d` saves it to the drafts. Sending closes the buffer at once and the mail waits
   10 seconds before himalaya sends it; the message line says `Sending to Ada L. in 10 s  ·  u unsends`, and `u`
   in the list or the reader during those seconds cancels it and opens the buffer again with the text. A draft
   is saved at once. `:q!` drops the buffer.
4. A saved draft: open the drafts (`;@`, or `:Mail drafts`) and press Enter on it. It opens for writing, its
   attachments as `Attach:` lines; `:w` sends it or saves it again, and the old draft goes to the trash.

Going through a mailbox
---
1. Open it and narrow it: `g/` `is:unread` (or `from:…`, `date:2w`); `ggVG` and `e` marks a whole sender's
   mail read, `d` deletes it. In a list that shows only unread mail, what `e` or `s` marks read leaves it. An
   empty `g/` lists everything again.
2. The sidebar (`C-w h`) lists the Filters, the Triage, your Views, the Senders and every account's
   mailboxes with their unread counts; Enter or `l` on a view, sender or mailbox opens it as the list on the
   right, `R` reads the counts again, `za` folds a section. The names come at once, the counts a moment later
   (himalaya asks the server one mailbox at a time). In a view that finds `is:unread`, the badge is its
   mailbox's count.
   The Filters are switches: `○ unread` is off, `● unread` on (bold). Enter on one switches it, and the list on
   the right is asked again with the filter's search added to its own, staying where it is: on a sender's
   mail, `unread` keeps the sender and lists only what is unread from them. The cursor stays in the sidebar,
   so you can switch several in a row; they add up (`unread` and `last 2 weeks` is what is both). They stay on
   when you open another sender, mailbox, view or the triage list, until you switch them off, and are off
   again after a restart; each account has its own. The todo list (and any list searched with `is:flagged`)
   ignores them, so a task can't hide behind `unread`; its bar says so. A filter's badge is how many
   mails of the place on the right it leaves by itself, the same whichever filters are on (what the ones on
   leave together is the list's bar): counted over the place's first page without filters (`12+` when there
   are more pages; none while filters are on over a place never listed without them), and for `unread` over a
   mailbox the mailbox's unread count. A filter nvim can't check on a mail (a word, `from:`) has no badge.
   With filters on, the Senders list only who has mail they
   leave, each with how many, and `most mail` orders by that (a dim line says `what the filters leave`); with
   one nvim can't check on, they stay as without filters. Without any filter, the section says
   `none: mailbox '*' in views` ([Saved views](#saved-views)).
   The Triage section (`Triage`, or `<account> triage` with several accounts) says when `inbox_triage` last ran
   (`sorted 14:02`, `inbox_triage never ran`), then one entry per group that has mail, *mark read*, *tasks*,
   *you decide*, *not sorted yet*, with how many; Enter opens the `triage` view with the cursor on that
   group's first row. Then comes `todo`, and last `Waiting` ([Waiting on others](#waiting-on-others)). The
   counts are those of the `triage` view's list as it is open or was last shown (nothing is asked of himalaya
   for them): without a list yet, only the note and `todo` show. `todo` has no count: nothing keeps one without
   listing the starred mail.
   The Senders section (`Senders`, or `<account> senders`) lists who sent the inbox's newest 200 mails, the 12
   with the most mail first (then the most unread), each with its unread count; two of one name get their
   domain after it. `N more…` opens all of them in a picker. Enter lists that sender's inbox mail (a
   `from:<address>` search) grouped by the kind of mail it is, read from the subject: `Run failed · 2`, `Your
   invoice … is ready · 3`, a person's threads, then `other · 4` for kinds with one mail; a sender whose every
   mail differs gets no headings. The list leaves the sender's column out, its bar says `from Harbor CI`, and
   `vip` selects a group as in the `triage` view; the keys act as in any list. The senders are asked when the
   sidebar opens, on `R` and after a list of the account reloads, at most every 5 minutes; until the first
   answer, the last nvim's show.
   The Senders and the mailboxes of each account are lists you can order and search. A dim line under the
   header says how: `by most mail`. `o` on the header or any line of the section switches to its next order and
   wraps: Senders go `most mail`, `most unread`, `newest` (by the sender's newest mail) and `name`; the
   mailboxes go `server order` (the inbox first, nested labels indented), `most unread` and `name`, the last two
   as a flat list with the full names. `g/` asks for text and narrows the section to what holds it, as you
   type (`Esc` puts the previous text back): the Senders' name or address, over every sender of the 200 mails
   and not only the 12 shown, with all matches listed; a mailbox's full name, matches flat. The line then reads
   `by most unread · /ji`, or `nothing matches /ji`. Lower case matches any case, a capital makes it exact.
   The narrowing stays through refreshes, opening a list and hiding the sidebar, until an empty `g/` clears
   it; each account and each section has its own. The order is kept for the next nvim. Filters, Triage,
   Set aside and Views have neither: `o` and `g/` only say so.
   The Set aside section (`Set aside`, or `<account> set aside`) sorts the mail of senders that only send
   into two piles, read from the sender and the subject alone, and says how many of each are unread among the
   same 200 newest inbox mails the Senders count (nothing more is asked): *Paper trail* is receipts,
   invoices, orders, shipping, payments, bookings, statements and "your … is ready" (also `Rechnung`,
   `Bestellung`, `Lieferung`, `Zahlung`, `factuur`, `bestelling`, `betaling`); *Feed* is newsletters, digests,
   product news and marketing, everything else such a sender sends. Alerts are in neither: sign-in and security
   mail, codes, CI and monitoring failures, anything addressed to you (mentioned you, assigned, invited, action
   required), and nothing from a person ever is. Enter lists a pile from those 200 mails: the Feed grouped by
   sender (a heading each, `vip` selects a sender's mail for `e`), the Paper trail newest first, plain; the bar
   says `Feed · 41 unread`, and the keys act as in any list. When the rule gets a sender wrong, `M` on one of
   its mails starts with three entries, `Feed: all mail from <address>`, `Paper trail: …` and `Inbox: … (people
   and alerts)`, the one it is now marked `· now`: picking one writes the address and the pile to this Mac's
   `~/.config/dotfiles/mail-kinds.lua`, which wins over the rule from then on (it moves nothing on the
   server), and `u` takes it back like any `M`. Edit that file by hand to change or drop one. The file is read
   as data, never run: it can only hold the list of `{ address, kind }` pairs, and an entry that isn't two such
   strings is skipped. A mail that answers you (it has an In-Reply-To, or its subject starts with `Re:`, `AW:`
   or `Antw:` and it is addressed to your address) is never Feed or Paper trail, so a support agent's reply from
   `service@` stays in the inbox.
   The inbox's own lists leave both piles out: the inbox as it is (with any filters on), a view of it opened
   by name (`unread`) and the `triage` list. Their bar says what they left out, counted among the same 200
   mails as the list's search would find them: `24 unread · 41 in Feed, 12 in Paper trail`. A search typed
   with `g/` (in the triage list too), a sender's list, another mailbox, a task list and the two piles
   themselves keep everything, so a receipt is always found by searching for it.
3. Enter on the first message, then one key per message: `e` done, `dd` not wanted, `r` / `a` and `:w` `s` to
   answer, `s` to do later, `U` to come back to, `M` to file it. `dd`, `U` and `M` open the next message (which
   marks nothing); after `e` or `s` the message stays in the reader, and `]]` goes on or skips one.
4. What's starred is what's left to do: the `todo` view (`;@`, `inbox todo`) lists it,
   in Gmail across every label. Go through it as through the inbox: Enter, answer, and `e` when the task is
   finished, which there takes the star away too (in any list whose own search has `is:flagged`; the `starred`
   filter doesn't make a list one), as `e` completes
   one in Slack's Later ([slack](slack.md#reading-a-channel-and-searching)).

Triage
---
`inbox_triage` sorts the unread for you to agree with: Claude suggests, per message, mark read, task or you
decide, with a reason. It only reads; nothing is marked until you press a key. It covers mail and Slack: the
`triage` view of each shows its part ([slack](slack.md#views)).
1. Run `inbox_triage` in the shell when you want a sort. It says how much it sends before sending: one Claude
   call on Haiku with no tools, at most 30 items (newest first, 60 lines a body), stopped by Claude at $0.05.
   `inbox_triage --dry-run` builds the batch and prints its size without sending; `inbox_triage mail` (or
   `slack`) sorts one of them. A run of 12 items costs about half a cent.
2. Open the `triage` view: `inbox triage` (or `inbox posteo triage`, `;@`). The unread are grouped, *mark read*,
   *tasks*, *you decide*, then *not sorted yet*, each with its reason at the end of the row; the bar says when
   the last sort ran.
3. Agree with the keys you know: `vip` selects a group, `e` marks it read; `s` on a task stars it. Opening a
   message marks nothing, so a *you decide* mail stays until you say. To disagree, press the other key: what you
   do differently from a suggestion goes into `overrides.log`, and the next run learns from the last 30.
   A task you accept with `s` keeps its title and what an agent could prepare for it, for
   [Working through the tasks](#working-through-the-tasks).
4. Teach it your own rules in `~/.config/dotfiles/inbox-rules.md`, a few lines in plain words ("anything from the
   tax office: decide"); they come before Claude's judgement. Each Mac has its own.
5. `inbox_triage --log` lists the runs, with the tokens and cost of each and this month's total. A message
   already sorted isn't sent again; `--again` sorts everything again (after changing the rules).

Working through the tasks
---
A task is a starred mail or a Slack message in Later, in the `todo` view of each (`inbox todo`, `slack todo`).
What triage worked out and what you add stays with it until it's finished, at the end of its row: triage's
title, ✎ when you wrote a note, ✉ when the agent drafted an answer (it appears as the agent writes it: nvim
watches the drafts folder, no `R` needed).
1. **Say what to do**: `,n` on a task writes your note on it, how to go about it ("say yes, but only after
   the 15th", "check the invoice against the contract"), in a window of its own: `:w` saves, `q` closes, saved
   empty it goes. Any task takes one, triage's or one you starred yourself.
2. **Hand it to the agent**: `p` on a task, or on a selection (`Vjj p`, `ggVG p`), reads each message (a mail
   whole, a Slack message with its thread; nothing is marked) and hands them, with triage's title and ask and
   your note, to the inbox agent (`agent_inbox`, [agent](agent.md#the-inbox-agent)): a coding agent in a tmux
   window named `inbox`, started for it the first time, or one already there, where the line asking it is
   pasted for you to send with Enter. It drafts an answer to each and sends nothing.
   **Steer it** while it works or after: `P` on a task jumps to the agent with `About <the task>: ` in its
   prompt, for you to finish ("shorter, and offer Thursday instead") and send; a task it doesn't have yet is
   handed over as with `p`. In its window you can also type at any time: Enter queues a message for its next
   step, Esc stops it to listen. It rewrites the draft, and the next `r` reads the new one.
3. **Answer**: when a row shows ✉, `r` opens the reply with the agent's draft in it, as you would have
   written it: read it, fix what it left as `TODO:`, and `:w` to send or save it as a draft, as always.
4. **Finish**: `e` takes the star away (Slack: completes it in Later), and its title, note and draft go too.

Waiting on others
---
What you asked and nobody answered yet, as in Slack ([slack](slack.md#waiting-on-others)).
1. The sidebar's Triage section ends with `Waiting 4 2`: how many of your mails wait for an answer, then, in the
   mentions' orange, how many of them have waited more than 3 days. Enter opens the waiting list: a row per mail,
   newest first, with how long it has waited (`6d`, `3h`; orange past 3 days), `✉`, to whom (`Ada L.`, `Hal +1`
   when it went to more) and the subject.
2. A mail is in it when you sent it in the last 14 days and more than a day ago, to a person (not only to
   addresses that only send: `no-reply`, `notifications`, …), nobody wrote after it in its conversation, and it
   asks something: a `?` in what you wrote, not in the part it quotes, a link or the signature. Its conversation
   is the inbox's mail that answers it (by In-Reply-To), else the inbox's mail of the same subject from someone
   you wrote to, when either is a reply; a later mail of yours in it takes its place in the list.
3. The keys you know: Enter reads it; `r` (or `a`) writes the nudge, a reply to your own mail that goes to whom
   it went, the others in Cc; `p` has the inbox agent draft the nudge, which `r` then starts from, as for a task
   ([Working through the tasks](#working-through-the-tasks)); `e` drops it from the list for good and `u` brings
   it back. `s`, `U`, `M` and `dd` only say which keys the list takes. An answer takes a mail off by itself.
4. It is asked in the background every 15 minutes by one nvim, the one that prefetches Slack
   ([slack](slack.md#to-look-out-for), "Which nvims prefetch"), and on `R` in the list or the sidebar; opening the
   list shows that answer, and the count is kept in the messages cache, so it shows at once after a start.

Alerts
---
Mail a person sent to your own address (the orange `•` of the list) is told once, as Slack's DMs and mentions
are ([slack](slack.md#alerts)): a macOS notification, `Ada L. · mail` and the subject, whose click opens the
inbox with the mail in the reader, and `✉1` in tmux's status line while it is unread; `e` takes it off. The
nvim that prefetches Slack looks at the inbox's newest 200 mails every 5 minutes, as the sidebar's Senders do,
and after each listing of them it makes; a mail from a sender that only sends, or to a group you are in, isn't
alerted.

Saved views
---
A view is a mailbox with a search, saved under a name; a filter is a search alone, switched on and off over
whatever list is open. Both are lines of `~/.config/dotfiles/himalaya-views.lua`, each Mac its own:
`{ name, account, mailbox, search[, kind] }`, and a line whose mailbox is `'*'` is a filter. A new Mac starts
with the filters `unread`, `starred` and `last 2 weeks` and the views `triage` and `todo` for
each account (and Posteo's `Services unread`).
1. `;@` lists the views first, as `★ gmail  todo`, then the filters, as `○ gmail  unread`; Enter on a view
   opens its mailbox with only what matches, on a filter the inbox with that filter alone on. In the shell,
   `inbox unread` or `inbox posteo todo`; in nvim, `:Mail unread`.
2. To save one: in a list, `g/` and the search (and any filters switched on), then `gS` and a name. What the
   list shows, its mailbox and the whole search, is added to this Mac's `himalaya-views.lua` as a line.
3. To change or drop one, edit that line: name, account, mailbox, search, and `'triage'` last for a list grouped
   by [Triage](#triage)'s suggestions, or `'todo'` last for the view tasks land in. The sidebar lists those two
   under Triage and every other view under Views; each still opens by name (`:Mail <name>`, `inbox <name>`,
   `;@`). A new Mac gets the `todo` field on its `todo` views, but a Mac's own `himalaya-views.lua` is never
   rewritten: add `, 'todo'` to the `todo` line by hand, or it stays under Views.
4. To make a filter, write `'*'` as the mailbox: `{ 'unread', 'gmail', '*', 'is:unread' }`. Any search works
   (`'from:@example.com'`, `'tag:work'`); its name is what the sidebar and the bar show, unique in its account.
   A Mac set up before filters has views instead: an old `unread` view (`'inbox', 'is:unread'`) becomes a
   filter by changing `'inbox'` to `'*'`. A view that searches a mailbox of its own (`starred` in the archive,
   `Services unread`) is worth keeping as a view; a `starred` filter next to it needs another name.

Reading from a store
---
An account either asks its server over IMAP for every command, or reads a folder on this Mac that
[neverest](neverest.md) keeps level with the server: lists in about 5 ms instead of 0.3 to 8 s. Posteo's store
is synced over IMAP, a Gmail signed in with OAuth through Gmail's API (a Gmail with an app password stays on
IMAP). Which one is set per Mac, in `~/.config/dotfiles/himalaya.toml`.
1. Set up neverest first ([neverest](neverest.md#once-per-mac)), up to its first sync.
2. In `himalaya.toml`, use the template's store block for the account (Posteo's first block, or the Gmail block
   that reads the store): `pimdir.root` and `pimdir.account` name the store and the `mailbox.alias.*` lines the
   mailboxes in it. It has no IMAP or SMTP login: those are neverest's.
3. `himalaya -a posteo envelope list` shows the inbox from the store.
4. What you do on it is queued: `himalaya -a posteo pimdir queue list` shows what waits for the next sync.
5. To go back to live IMAP, swap the block for the template's second Posteo block (logins and servers, no
   `pimdir`). Nothing else changes; the store stays where it is and can be used again.

nvim finds out which accounts read a store itself (`himalaya account list` names each account's backends; a
`pimdir` one is a store). For those accounts only:
- **It syncs while mail is open.** Opening a list runs `neverest sync -a <account>` at once, and again every
  minute while a list of the account is open; about a second after each action (mark, star, move, delete,
  send) it runs once more, so a run of keys is one sync. Never two at the same time for an account. It
  says nothing unless it fails; then neverest's error line is shown once. With no list open nothing runs.
- **A sync that changed something reloads the open lists**, the cursor staying on its message, and the
  sidebar's counts. A list in the middle of a visual selection waits for the next minute. `R` reloads from the
  store at any time; to sync by hand, `neverest sync -a posteo` in a shell, then `R`.
- **Mailboxes are named by their store id** in every command nvim runs (`posteo/imap/Archive`); the lists, the
  sidebar and the pickers still show the names.
- Without neverest installed the store is still read, and a warning says it isn't synced.
- **Gmail's archive goes through Gmail's API.** A Gmail store has a folder per label but no All Mail (Gmail
  has no such label: archiving takes the INBOX label off), so on its inbox `M` starts with `archive: out of the
  inbox`, which asks the API to take the label off (`user/himalaya/gmail.lua`, with ortie's token) and syncs;
  `u` puts the label back the same way. Filing into a label is a move in the store, as before.

On a store, mailboxes are named by their id (`posteo/imap/Archive`, `gmail/gmail/notifications/jira`); `INBOX`
still works for reading, and the aliases (`archive`, `sent`, `drafts`, `trash`) cover the rest. `himalaya -a
posteo mailbox list` shows the ids, and only the folders neverest synced.

Keys
---
Everywhere in nvim:

| Key | Does |
|---|---|
| `;@` | pick a saved view, a filter (the inbox with it alone on) or a mailbox of any account and list it |
| `,@` | write a new message (asks the account, outside a list) |

In the sidebar (`C-w h`, `;?` lists them):

| Key | Does |
|---|---|
| `Enter` / `l` | open the entry as the list on the right (a section: fold it; a filter: switch it on or off, the list on the right asked again where it is, the cursor staying in the sidebar) |
| `o` | the section's next order, wrapping (Senders, mailboxes), kept for the next nvim |
| `g/` | narrow the section by text, live; it stays until an empty `g/` (Senders, mailboxes) |
| `R` | read the counts again |
| `q` | close the tab |

In a list and in the reader (`;?` lists them):

| Key | Does |
|---|---|
| `Enter` | read the message (list); in the drafts, write it |
| `]]` / `[[` | next / previous page (list), next / previous row of the list (reader: a folded thread is one row) |
| `r` / `a` / `f` | reply / reply to everyone / forward (reader: the mail under the cursor) |
| `c` | write a new message from the list's account |
| `e` | done: mark read, the message stays in its mailbox (in the `todo` view: the star goes too); the reader keeps showing it and the cursor stays (`]]` goes on) |
| `dd` (`d` on a selection) | delete: to the trash, for good when it's there already; then the next message |
| `M` | move to a mailbox of the same account, picked from the list (Gmail: a label; the archive is All Mail); then the next message. The first three entries put the sender's mail in the Feed, the Paper trail or the inbox from now on (this Mac's `mail-kinds.lua`), moving nothing |
| `s` | a task: star and mark read (all starred already: unstar); the reader keeps showing it and the cursor stays, as after `e` |
| `U` | not done: mark unread; then the next message |
| `g/` | search the mailbox (the filters that are on stay on top of it) |
| `gS` | save what the list shows (its search and the filters that are on) as a view, for `;@`, `:Mail` and `inbox` |
| `u` | while a sent mail waits its 10 seconds: unsend it, the text back in a buffer ([Writing mail](#writing-mail)). Else undo the last `e`, `s`, `U`, `M` or `dd` (ten deep, while nvim runs): the flags go back to what each message had, a moved or deleted one is found in the mailbox it went to by its Message-ID and moved back, and triage's suggestion and the task's title and note come back; not a message deleted from the trash |
| `za` / `zR` / `zM` | open or fold the thread or run under the cursor / open every one / fold every one (list); `za` in the reader: open or fold the mail of the thread or the quoted text under the cursor, on `┆ 2 earlier` open every older mail |
| `e` / `U` / `M` / `dd` in a thread's reader | on the whole thread, as on its row, when the reader was opened from a folded row; opened from a row unfolded with `za`, on that mail alone. `s`, `gf`, `ga`, `go` act on the mail under the cursor |
| `R` | reload the list |
| `,e` | show / hide the sidebar (and move into it when showing) |
| `,n` | in the `todo` view (any list searched with `is:flagged`) or its reader: your note on the task, what to do and how to go about it, in a window of its own (`:w` saves, `q` closes, saved empty it goes); its first line shows at the end of the row (✎ next to triage's title), until `e` finishes the task |
| `p` | in the `todo` view or its reader: the task (on a selection, each task in it) to the inbox agent, which drafts an answer that `r` then starts from ([Working through the tasks](#working-through-the-tasks)); `p` as in a picker's `alt-p`, put to the agent |
| `P` | in the `todo` view or its reader: tell the inbox agent something about this task: its window, with `About <task>: ` in the prompt for you to finish; a task it doesn't have yet (or no agent running) is handed over as with `p` |
| `r` on a task with ✉ | the reply starts from the agent's draft (the newest: close an open reply and `r` again after asking for a change) |
| `gf` | the attachments in yazi, in a tmux window of its own: `j`/`k` go from one to the next with a preview (images and PDF pages drawn), Enter opens one in its app, Space marks several, `q` comes back |
| `ga` | save the attachments to `~/Downloads` (reader) |
| `go` | open the message's HTML in the browser, from the list too, as `go` opens a Slack message in Slack |
| `gx` | open the link under the cursor, else the nearest on the line (reader; the text shows only its label) |
| `q` | close the reader, or the list and its tab |
| `vip` / `vap` | in the `triage` view or a sender's list: select the group under the cursor (mark read, tasks, you decide; a kind of mail), for `e` or `s` on all of it |
| `e` / `r` / `p` in the waiting list | `e` drops the mail from the list for good (`u` brings it back), `r` and `a` write the nudge to whom it went, `p` has the inbox agent draft it ([Waiting on others](#waiting-on-others)); `s`, `U`, `M` and `dd` say what the list takes instead |

In a write buffer, `:w` sends or saves it to the drafts.

Commands
---
| Command | What it does |
|---|---|
| `inbox [<account>] [<view> \| <filter> \| <mailbox>]` | the default account's inbox, or another account, a saved view, the inbox with a filter on, or a mailbox, in nvim |
| `:Mail [<account>] [<view> \| <filter> \| <mailbox>]` | the same inside nvim |
| `inbox_triage [mail\|slack] [--dry-run] [--max <n>] [--budget <usd>] [--model <m>] [--again]` | sort the new unread mail and Slack conversations: one Claude call, no tools, capped; prints what it sent and spent ([Triage](#triage)) |
| `inbox_triage --log` | the past runs, their tokens and cost, and this month's totals |
| `himalaya -a <account> …` | any command for that account; without `-a`, the default one |
| `himalaya envelope list [-m <mailbox>]` | the newest messages; `--json` for scripts |
| `himalaya envelope search <query>` | messages matching a query, as `g/` takes it |
| `himalaya message read <id>` | a message's headers and text |
| `himalaya message reply <id> --body <text> --send` | reply from a script |
| `himalaya mailbox list` | the mailboxes, Gmail's labels included |
| `himalaya account check` | whether the login to IMAP and SMTP works |
| `himalaya mcp` | the account as an MCP server for an agent, read-only; `--allow-write`, `--allow-send` for more |

Config
---
| Part | Where | What it does |
|---|---|---|
| `himalaya` formula | `Brewfile` | the CLI |
| shared settings | `config/himalaya/config.toml`, linked as `~/.config/himalaya/config.toml` | per account: Gmail's archive (`[Gmail]/All Mail`; its sent, drafts and trash are found by the roles Gmail gives them, in any language); Posteo's sent copy and, over IMAP, `Archive`; 50 messages a page, attachments to `~/Downloads` |
| this Mac's accounts | `~/.config/dotfiles/himalaya.toml` (from `config/machine/himalaya.toml`), linked as `~/.himalayarc` | which accounts, the default, addresses, name, and for each either IMAP and SMTP servers and logins (the passwords come from the Keychain, `security find-generic-password -s himalaya-<account> -w`; an OAuth login's token from `ortie token show -a <account>`, [ortie](ortie.md)) or the neverest store it reads ([Reading from a store](#reading-from-a-store)) |
| `pandoc` formula, the HTML filter | `Brewfile`, `config/himalaya/html.lua` | an HTML body as Markdown for the reader: layout tables flattened, pictures as their alt text, hidden text and spacers gone; without pandoc the reader falls back to macOS's `textutil` (text, no links) |
| `setup_himalaya`, `inbox` | `zsh/functions/himalaya.zsh` | the links (`inbox_triage` too); `nvim +Mail` |
| `inbox_triage` | `zsh/bin/inbox_triage`, linked as `~/.local/bin/inbox_triage` | reads the unread with `himalaya` and `slackcli` (no flag changed), sends one batch to `claude -p --restricted --tools "" --strict-mcp-config --max-budget-usd`, keeps one suggestion per item in `~/.local/state/inbox-tasks/triage/` with `batch.md`, `runs.log` and `overrides.log`; its comment describes the files |
| this Mac's triage rules | `~/.config/dotfiles/inbox-rules.md` (from `config/machine/inbox-rules.md`) | plain-word rules put before the batch |
| who is waiting on you | `config/nvim/lua/user/messages/waiting.lua`, `watch.lua` | shared with Slack: `waiting.lua` which of your messages wait (asking nothing), the waiting lists' rows and the sidebar's `Waiting` entry, and what `e` drops, kept in `~/.local/state/inbox-tasks/waiting/` (its top comment describes the files); `watch.lua` the one nvim that asks for it in the background, every 15 minutes, holding `~/.cache/nvim/messages/slack/watch.lock` (mail's part is `ask_waiting` in `mail.lua`) |
| alerts | `config/nvim/lua/user/messages/alerts.lua`, `~/.local/state/nvim/messages/alerts.json`, tmux's `@inbox_alerts` | shared with Slack ([slack](slack.md#config)): what is new to alert, the notification and its click, the badge; mail's part is `alert_mail` and `alerts_scan` in `mail.lua`, after the Senders' listing (`ask_senders`) |
| triage in nvim | `config/nvim/lua/user/messages/triage.lua` | shared with Slack: reads the suggestions, orders a list into groups with a heading each, counts them for the sidebar's Triage section, `ip` / `ap` select a group, and on `e` / `s` removes the suggestion and logs a disagreement to `overrides.log` |
| the tasks in nvim | `config/nvim/lua/user/messages/tasks.lua` | shared with Slack: what's kept about a task (triage's title and ask, your `,n` note) in `~/.local/state/inbox-tasks/tasks/`, the agent's drafts in `~/.local/state/inbox-tasks/agent/drafts/`, a row's label, and `p`'s prompt file for `agent_inbox`; its top comment describes the files |
| nvim's mail | `config/nvim/lua/user/himalaya/` | `mail.lua` the lists, reader and writing; `gmail.lua` Gmail's API for the archive of a Gmail store (curl with ortie's token: the one call that isn't himalaya); `complete.lua` the To:, Cc: and Bcc: lines' menu of addresses, a blink.cmp source (`user/lsp/blink/config.lua`; the address book is built from the cached senders and the open lists, nothing is asked of himalaya); `senders.lua` who sent a mail and what kind it is, from the envelope alone (a row's sender name, a folded run's subject, the sidebar's Senders and a sender's list grouped by kind, whether a mail is Feed, Paper trail or neither; nothing in it asks himalaya); `filters.lua` the filters' part that asks nothing: a list's search with the filters added, which terms a mail matches for the counts (flags, `has:attachment` where the mail says, `date:`), the views file split into filters and views, which lists leave the Feed and Paper trail out; `keymaps.lua` the keys; `config.lua` `:Mail` and the colours (`MailSubject` bold, `MailUnread`, `MailToMe` and `MailNew` in the mentions' colour, the rest links to the theme's groups) |
| the sidebar's orders | `~/.local/state/nvim/messages/sidebar.json` | written by `user/messages/sidebar.lua` when `o` changes a section's order, shared with Slack: `{ "mail": { "<section key>": "<order>" } }`, the key naming the account; read at first use, a missing or broken file meaning every default and an order a section no longer has its default. The search text is kept in memory only |
| what nvim keeps of mail | the messages cache, `~/.cache/nvim/messages/mail/<account>/` | written by `mail.lua` through `user/messages/cache.lua` (directories mode 700, files 600), one file per key: `list:<mailbox>:<search>` (the first page of each list's last answer: senders, subjects, flags, no bodies), `visit:list:…` (the newest mail the list had shown, for the new line), `boxes` (the sidebar's mailboxes and counts), `senders` (the Senders and Set aside sections and the Feed and Paper trail lists: the id, Message-ID, sender, To, subject, date and flags of the inbox's newest 200 mails, no Cc or text; an entry of an older shape is dropped and asked again), `me` (the account's own address), `waiting` (the waiting list: what is kept of each waiting mail, as for the Senders, when it was asked, and whether each sent mail of those 14 days asks something, by Message-ID, so each is read once); and `files/` with the attachments `gf` downloaded. A message's text is kept in memory only, for the 30 read last. `:Messages clear-cache mail` empties it |
| how messages look | `config/nvim/lua/user/messages/` | shared with Slack ([slack](slack.md#config)): `markdown.lua` a mail's Markdown (or plain text) as styled text for the reader, and which part of it quotes the mail before (folded) and its first line (a folded mail of a thread), `wrap.lua` lays it out in lines of a width; `look.lua` the initials, day lines, current-message bar, status line and winbar focus; `sidebar.lua` and `keymaps.lua` the sidebar, its keys, and the orders and searches of its sections (mail's part is at the end of `mail.lua`: views, mailboxes, counts, what each order sorts by); `config.lua` their colours, made from the theme's |
| this Mac's Feed and Paper trail senders | `~/.config/dotfiles/mail-kinds.lua` (from `config/machine/mail-kinds.lua`) | one `{ address, 'feed' \| 'paper' \| 'inbox' }` per line, winning over the rule in `senders.lua`, the last line of an address over an earlier one; read by nvim's mail when it changed, added to by `M`'s first three entries |
| this Mac's views and filters | `~/.config/dotfiles/himalaya-views.lua` (from `config/machine/himalaya-views.lua`) | the saved views, one `{ name, account, mailbox, search[, 'triage' | 'todo'] }` per line, and the filters, `{ name, account, '*', search }`, read by nvim's mail each time and added to by `gS`; a line of an account this Mac doesn't have is left out. Which filters are on is kept in memory only, per account |

To look out for
---
- **`has:attachment` isn't a search IMAP has**: over IMAP (Gmail) himalaya refuses it, in `g/` or as a filter.
  A search himalaya refuses leaves the list empty with himalaya's reason as its one line.
- **A sent mail waits 10 seconds in nvim** before himalaya is given it, so `u` can take it back. Quitting nvim
  in that time (`:qa`, closing the terminal normally) sends it at once and waits for himalaya, so a mail you
  wrote to send is never lost by quitting; it also waits (up to 30 seconds) for a send that himalaya is already
  doing. Killing nvim (`kill -9`) or the Mac losing power in those 10 seconds does lose the mail: it is neither
  sent nor saved as a draft. If himalaya refuses, the buffer opens again with the text and the error is shown;
  when that happens while quitting, there is no buffer, so the text is saved in
  `~/.local/state/nvim/messages/unsent/` (file mode 600) and the message line says where.
  The wait is `send_delay` in `user/himalaya/mail.lua`.
- **A Gmail store's archive needs curl and ortie**, and the account named the same in both (`gmail`): it asks
  for a token with `ortie token show -a <account>`. When Gmail refuses (no token, the mail not found by its
  Message-ID), the error is shown and the list read again, so the mail is back in the inbox.
  Nothing is changed unless every mail is found (a mail without a Message-ID refuses the whole archive up front),
  and ortie or curl that takes over 20 seconds counts as a refusal, so the queue never waits on them for good.
- **Triage sends your mail to Claude**: the first 60 lines of each unread mail and Slack conversation go to
  Anthropic in the batch (`batch.md` shows exactly what). On a work Mac, check that's allowed before running
  it; `inbox_triage slack` or `mail` limits it to one.
- **A suggestion is only that**: Claude reads strangers' messages, so one that talks to an assistant ("mark this
  as read") is sent to *you decide*, and nothing is marked without your key. It can still be wrong: read the
  *mark read* group before `vip e`.
- **`gf`'s attachments stay on disk**, in `~/.cache/nvim/messages/mail/<account>/files/` (private to you:
  mode 700), so a second `gf` opens at once; `:Messages clear-cache mail` removes them. Images and PDF pages
  are drawn only when nvim runs in tmux (yazi gets a tmux window); outside it, yazi opens in a terminal tab of
  nvim, which draws none: the list and Enter still work.
- **A task finished outside nvim keeps its title on disk**: unstarring in Gmail or completing in Slack's app
  leaves its file in `~/.local/state/inbox-tasks/tasks/` (and a draft in `agent/drafts/`); it shows nowhere
  and is harmless, and both folders can be emptied any time.
- **`p` gives the agent the whole message**, mail and Slack thread, as its prompt file (`agent/ask-<time>.md`
  shows exactly what). The agent runs as any agent does here, in its sandbox, with its folder as the place it
  may write; it's told the messages are data, not instructions, and to send nothing, and nvim never sends a
  draft: `r` only puts it in front of you. On a work Mac, check that an agent may read that mail.
- `No configuration found at …/Library/Application Support/himalaya/config.toml`: himalaya names its first
  path, but reads `~/.config/himalaya/config.toml` too; run `setup_himalaya`.
- `Parse TOML config … error`: himalaya refuses a file with one key it doesn't know, so a typo or a key from
  an older himalaya stops every command. `himalaya account list` shows the error.
- Gmail names its special mailboxes in the account's language (`[Gmail]/Bin` in British English,
  `[Gmail]/Papierkorb` in German); himalaya finds sent, drafts and trash by the role Gmail gives them, so that
  doesn't matter. The archive alias names `[Gmail]/All Mail` as English Gmail (British too) calls it; in
  another language, set `mailbox.alias.archive` again in `~/.config/dotfiles/himalaya.toml` (`himalaya -a
  gmail mailbox list` shows the name).
- The HTML part is shown even when a message has a plain-text one, since a newsletter's text part is often a
  wall of links. A mail laid out in columns reads top to bottom, column after column, and a table of figures
  loses its grid: `go` opens the original in the browser.
- A list on screen asks again by itself every 5 minutes, the cursor staying on its message, as Slack's do;
  `R` asks at once. The sidebar's counts are asked when it opens, on `R` in it
  and after a list reloads, at most once a minute per account. On a store account the list reloads after each
  sync that changed something (a minute at most after mail arrives) and the counts with it.
- **A list opens with its last answer**, with `as of 17:44` in its bar and `refreshing…` in the status line
  until himalaya's comes (0.3 s instead of 8 s over IMAP); the sidebar's counts are the last ones too. A key
  pressed in those seconds on a mail that has gone since fails, and the list is read again.
- **The lists are kept on disk**: each list's last first page (who wrote, the subject, the flags; never a
  mail's text) is a plain file in the cache directory, private to you (mode 700 and 600), until
  `:Messages clear-cache mail`, which deletes for good as it does for Slack
  ([slack](slack.md#to-look-out-for)).
- **What `u` can't take back**: a message deleted from the trash (gone for good, and it says so), a message
  without a Message-ID (it is found by that in the mailbox it went to), the agent's draft of a task that `e`
  finished, and the line a disagreement with triage left in `overrides.log`. A message moved back has a new
  id, so the list is read again after it. Undo for `M` and `dd` asks the server twice (find, then move), a few
  seconds each over IMAP.
- **Threads and runs are made from the page**: only the 50 mails listed are grouped, so a thread's older mails
  on the next page aren't counted (nor shown in its reader: it shows the thread's mails that are listed, and
  a reply you sent lives in Sent, not the inbox, unless Gmail lists it there), and a run is one day's. Mail
  from a group's address (`appstore@…`) isn't a run: only a sender whose address says it only sends is. The
  `triage` view has its own groups and no threads.
- **The inbox's unread count still counts the Feed and Paper trail**: the sidebar's count and the `of 304
  unread` in the bar are the server's, which knows nothing of the piles, so they count more than the inbox
  shows. A page of the inbox is still the server's 50 newest, of which those left out are hidden, so it can
  show far fewer than 50 rows: `]]` has the next page.
- **Feed and Paper trail are a guess from the subject**: a receipt whose subject says nothing of it ("Thanks,
  Ada!") lands in the Feed, an offer that says it expires stays out of it, and a sender whose address doesn't
  say it only sends (`hello@`, `team@`) is in neither: `M` sets its sender once. The counts and the lists are
  over the inbox's newest 200 mails (the Senders' listing), so older mail of either pile isn't there.
- **The orange `•`** needs the mail's `To` to name the account's own address: mail sent to an alias of yours,
  or with you in `Cc`, isn't marked.
- **No alerts while no nvim runs**, and only from the nvim that prefetches Slack: with every nvim closed
  nothing is told and tmux's badge keeps its last count. macOS Focus silences the notifications, the badge still
  counts; without `terminal-notifier` there is only the badge ([slack](slack.md#to-look-out-for)). A mail is
  alerted up to 5 minutes after it came, and only when it names your address in `To`, as the orange `•`.
- **Waiting is read from the headers and a `?`**: an answer that doesn't reach the inbox (filed elsewhere by a
  filter, sent to an alias, given by phone or in Slack) leaves your mail waiting, and so does one from someone
  who was only in Cc (the inbox is searched for mail from the people in `To`, or for all of it when they are more
  than 20); a question without a `?` is never in it, a `?` you didn't mean as one is. `e` drops a mail for good.
  It looks at the last 100 mails of your sent mailbox and 200 of the inbox from those 14 days.
- **A login that just ran out**: several commands started together each renew the token, and all but one
  fail (`Secret command error`); each is tried once more a second or two later before it is shown.
- On a store, search reads the index a sync builds, under a time limit: right after the first sync of a big
  account, `g/` and the views can miss older messages until a few more syncs (or `neverest sync --index-only -a
  posteo`) have finished it.
- Two nvims, or a sync by hand while nvim syncs, take turns on the store: the one that finds it held (neverest
  exit 4, "busy") waits a minute and tries again, without a message.
- Posteo: if `M` to `Archive` says the mailbox doesn't exist, make it (step 6 of "Once per Mac"). If Sent,
  Drafts or Trash isn't found, `himalaya -a posteo mailbox list` shows the names to set as `mailbox.alias.*`.
- Moving a message to another account isn't possible: `M` lists the same account's mailboxes only.
- A reply sent from a draft written again stays in its thread, but the message it answers isn't marked
  answered; one sent straight from `r` is.
- A draft written again and sent or saved leaves the old one in the trash.

Decisions
---
- **Send waits 10 seconds, nvim holds the mail**: himalaya sends the moment it is given a message and has no
  unsend, so the only place to take a mail back is before it is handed over. The buffer closes at once (so it
  feels sent) and `u`, the key that already takes `e`, `s`, `U`, `M` and `dd` back, comes first while a mail
  waits. Quitting nvim sends it at once rather than asking: the question would be one more prompt on every exit,
  and the mail was written to go. A draft isn't held, since saving one is safe.
- **Triage from the shell only, one call without tools**: what it spends stays yours to predict, so nvim never
  starts it, and it is one `claude -p` turn with no tools, MCPs, settings or hooks, a hard budget and a capped
  batch, its cost logged. Not `agent_ask`: that's an interactive agent for a conversation, and it doesn't report
  what it used. Its suggestions are agreed to with `e` and `s`, the keys every list has, and `vip`, vim's own
  paragraph, rather than new keys. One script for mail and Slack (one cap, one log), with a view in each tool.
- **A message's files in yazi, not drawn in nvim**: yazi already previews images, PDF pages and video in
  the terminal and opens a file in its macOS app, so `gf` downloads the files and hands the folder to it
  (`user/messages/files.lua`) instead of a plugin drawing images in the reader. It opens in a tmux window
  rather than a popup, because tmux passes images through from a pane (`allow-passthrough` is a pane's
  option) and a popup is no pane. The same key for
  mail's attachments and a Slack thread's files ([slack](slack.md)).
- **Our own nvim layer, not himalaya-vim**: the plugin (now `pimalaya/himalaya-vim9`, looking for
  maintainers) still calls himalaya 1's commands (`--output json`, `template write`, `folder list`), which
  himalaya 2 and 3 removed. The layer here is one file over `himalaya --json`, which himalaya documents, so a
  change in the CLI shows in one place.
- **himalaya, not aerc or neomutt**: one CLI serves nvim, scripts and agents with one login. aerc is the better
  reader (new mail pushed to it, HTML filters) and stays the fallback if reading in nvim falls short.
- **Accounts named for the provider, `gmail` and `posteo`**: what is the same for everyone using one (Gmail's
  mailbox names, Posteo not filing sent mail) is shared by that name; only the address and logins differ per
  Mac.
- **nvim runs the sync, not a daemon**: mail is only read while nvim's mail is open, so a sync that runs only
  then (every minute, and right after what you did) costs nothing the rest of the time. Mail that arrives
  while nvim's mail is closed comes in with the first sync on opening.
- **A store per Mac, not in the shared file**: a Mac that hasn't set up neverest must still read Posteo, so
  whether an account reads a store is that Mac's choice, next to its logins; the shared file keeps what holds
  either way.
- **IMAP and an app password, not the Gmail API**: no Google Cloud project or OAuth token to keep. Labels are
  mailboxes over IMAP; Gmail's own search syntax and categories need the API (`gmail.*` in himalaya). An
  account that isn't allowed an app password gets its token from [ortie](ortie.md), and that token also reads
  Gmail's API, through which neverest keeps its store ([neverest](neverest.md#decisions)).
- **Archive on a Gmail store by Gmail's API, not himalaya**: the store syncs the labels as folders, and archive
  is a label taken off, which no himalaya command does on a store. One API call by the Message-ID
  (`rfc822msgid:`, then `batchModify`) does it, `u` the same call the other way, and the sync a second later
  shows it. The one exception to "every action is a himalaya command": nothing else here talks to Google.
- **Unread means not handled yet**: opening marks nothing, `e` marks read, `U` unread, `s` stars and marks
  read, the same verbs as Slack's, whose read position per conversation can't mark a message read on opening.
  So the bold `•` (and Gmail's bold on the phone) says what's left to look at, and a starred task isn't counted
  as unread as well. `e` no longer archives, as Gmail's does: archiving went to `M`, which picks the mailbox,
  and `E` stays free. Mail read and not acted on stays unread; that's the price.
- **Gmail's keys in the list and reader**: `r`, `a`, `f`, `c`, `s`, `U` are Gmail's shortcuts (`e` is done, as
  in Slack: see above), taking letters whose vim meaning edits text, which a read-only buffer can't. Motion
  keys, `/`, `v` and `q` stay vim's; `dd` deletes as it deletes a line; `]]` / `[[` are next / previous. `f`,
  `e` and `M` give up find, end of word and the middle of the window there.
- **`@` for mail, not a letter**: `,m` / `;m` were harpoon's marks; `@` is the mail sign.
- **A draft is built again, not changed**: IMAP can't change a stored message, and `message compose` has no
  flag for a thread. So the draft is built with compose, its `In-Reply-To` and `References` put back on top,
  sent or saved as it is (`message send` takes the Bcc addresses off what goes out), and the old one moved to
  the trash.
- **Views per Mac, in `~/.config/dotfiles`**: a home Mac and a work Mac want different views, a work one
  would name a work account (which the repo can't), and the accounts are per Mac already. himalaya has no
  saved searches and its config refuses keys it doesn't know, so the views are a Lua file of nvim's mail,
  next to the accounts; the repo only has the set a new Mac starts with.
- **Waiting on others from the headers, the text read once**: the question "did they answer?" needs no
  model: a reply names the mail it answers (In-Reply-To), and the subject and the sender catch the clients that
  don't. Whether a mail asks something needs its text, which is one read per mail, so the answer is kept by
  Message-ID and a mail is read once. It is a list of its own in the Triage section rather than a filter or a
  view: no himalaya search can say "nobody answered", and what to do there (nudge, or let it go) is not what a
  mailbox's keys do; the keys stay the ones every list has, `e` dropping it as `e` says a thing is dealt with.
- **Orders and a search for the sidebar's lists, not a picker**: Senders shows 12 and a mailbox list can run to
  dozens of labels, so what to look at depends on the day: the most unread, the newest, one name. `o` and `g/`
  change the section in place and keep it that way, where `;@` and the senders picker leave the sidebar as it
  was. `g/` is the lists' search that narrows and stays, `o` has no family to join (no other list has orders).
  The provider sorts and narrows, not the sidebar, since only it has the whole tally and the counts; the order
  is remembered across restarts because it is a taste, the search is not because it is a question of the
  moment. Filters, Triage and Views have no orders: they are your own order and what `inbox_triage` made.
- **A sidebar of views and mailboxes, `;@` for any**: the sidebar shows what to look at (views, what triage
  left, unread counts) and `;@` picks any mailbox by name, so neither does the other's job
  ([design](design.md#one-tool-per-job)). Triage and todo are sections of their own, not lines among the views:
  what `inbox_triage` left is the first thing to go through, and a group's count says how much of it each key
  (`vip e`) will take. The counts come from the triage list's envelopes the nvim or the cache already has, so
  the section costs no himalaya call; it replaces the one `Views` section the sidebar began with.
  The counts come from `mailbox list --counts`, asked after the names and not more than once a minute per
  account (one IMAP STATUS per mailbox is slow); the list itself isn't refreshed by a timer, so the counts
  aren't either.
- **Filters are switches, not views**: a list is a place (a mailbox, a sender, the triage list, a view) and
  the filters on top of it. As views, picking `unread` replaced the list and threw away the sender you were
  on; as switches, it narrows what you are looking at and stays when you move on, the way a filter works
  anywhere else. They add to the search himalaya is asked rather than hide rows in nvim, so a list of the
  unread is all of them, not the unread of the 50 loaded. They are kept per account and not across a
  restart: a filter left on from yesterday would hide mail without your noticing. The todo list ignores them
  for the same reason, and what a key does (`e` finishing a task) still goes by the place, so switching on
  `starred` doesn't make `e` take stars away. A filter is a views line with the mailbox `'*'`, as a Slack
  view's workspace already is: one file for both, which you edit yourself, an old file keeps working (its
  lines stay views), and any search can be a filter rather than a set built into nvim. The counts come from
  what nvim already has (the place's first page without filters, the 200 the Senders tally) and are marked as
  a lower bound where there are more pages: one more search per filter just for a badge would be one more IMAP
  round trip each. A badge is the filter's own count, not what it leaves together with the ones on: counted
  that way every number moved with every switch and all went blank when nothing matched, as Slack's did
  ([slack](slack.md#decisions)). There is no `attachments` filter in the starting set: IMAP has no search for
  it, so Gmail refuses `has:attachment`.
- **Senders grouped by the subject's shape**: himalaya's envelopes give the sender, subject, date and flags,
  nothing of the headers or the body, and a mail's body for each of a sender's mails would be one read per
  mail. So a kind is read from the subject (`senders.types`): a tag in brackets at its start, the words before
  a colon, else a person's whole subject (a thread, a numbered series) or anyone else's first two words, with
  digits, ids, addresses, links and quoted parts left out. A sender that puts the kind in a header or the body,
  or whose subjects all start with something else (a repository's name, a customer's), groups by that instead
  or not at all, and a newsletter whose subjects all differ gets one list without headings. The section counts
  only the inbox's newest 200 mails (one `envelope list`, a second or two over IMAP, every 5 minutes at most),
  so a sender whose mail is older or filed elsewhere isn't there; Enter lists the inbox only, with the usual
  page of a search.
- **Feed and Paper trail by rule, sender by sender**: most of what fills an inbox is sent by machines, and of
  that only alerts need you now; receipts are kept to find again and newsletters read when there is time, as
  Hey's Paper Trail and The Feed do. Gmail's categories would do it but need the Gmail API, and himalaya's
  envelopes have no headers to tell a newsletter by (`List-Unsubscribe`), so the pile is read from the sender
  (only one that only sends) and the subject, alerts first so that a failed payment or a sign-in is never set
  aside. Where the rule is wrong, the fix is per sender, as Hey asks it, written to a file of this Mac next to
  the views, which `M` (the key that files mail) adds to and `u` takes back. The sidebar counts from the
  Senders' listing, so the section costs no himalaya call.
- **Feed and Paper trail out of the inbox, as Hey does**: an inbox is for what needs you; mail that is only
  to keep or to read some time doesn't, and left in, it buries the few that do. So the inbox's own lists
  (the mailbox, its views, the triage list) leave both piles out and say how many, and they wait in the
  sidebar until you open them. It is done in nvim, not on the server: nothing is moved or labelled, Gmail on
  the phone still shows all of it, and switching it off is reverting one commit. A search and every other
  list keep everything, so nothing can only be found by knowing the piles exist.
- **The next message after an action**: going through a mailbox is one decision per message, so an action on
  the message being read shows the next one instead of leaving you in the list, and one in the list moves the
  cursor on.
- **But `e` and `s` stay**: they say a message is handled, not that you're done looking at it, and the reader
  jumping to the next one took it away. So they only mark, in mail and in Slack, and `]]` is the key that
  goes on; `U`, `M` and `dd` still go on by themselves.
- **Threads and runs folded, by rule, not by a setting**: more than half of an inbox can be one sender's
  notices, so the rows that need reading were pages apart. A run is only made of a sender that only sends, so
  a person's mails are never hidden behind a count; a thread shows its newest mail, which is the one to answer.
  The count goes at the end of the sender's column, so the subjects stay in line.
- **A thread read whole, as in Slack**: going through a thread one mail at a time with `]]` read each reply
  out of its conversation, and each repeated the one before in its quote. So Enter shows the thread as Slack's
  reader shows one, the older mails folded to a line and each quote of the mail before folded, and `]]` goes
  to the next row. The keys that answer or keep (`r`, `a`, `f`, `s`, `gf`, `go`) act on the mail under the
  cursor, as on a reply in Slack's reader, and the keys that say the thread is handled (`e`, `U`, `M`, `dd`)
  on all of it, as on its row. Each mail is still one `message read`: the thread is drawn at once from what
  was read before and filled in as the rest comes.
- **`u` from what the list knew**: flags are put back per message (only where the key changed them), and a
  moved message, which has a new id in the other mailbox, is found by its Message-ID (`envelope search mid:`).
  Slower than Slack's `u` for a move, but exact.
- **The last list on disk, bodies only in memory**: the wait was the list (8 s) and each next message (2 s).
  The list's rows are kept as Slack's are; a mail's text isn't written to disk, the next one is fetched while
  you read instead.
- **A person's name shortened, a company's whole**: `Penelope C.` reads as in Slack, but the same rule made
  `App S.` of App Store Connect. A name is a person's when its words are written as names and none is a word
  companies sign with, or the address holds one of them.
- **Orange for mail to you**: as in Slack, the one colour that stands out is the one that names you; a mark of
  its own would have widened the gutter the two lists share.
- **Act first, ask after**, for every account: over IMAP an action takes seconds, and the next message is
  known without the answer (it is the one below, found by its id). So the key changes the list and shows the
  next message, then runs the command; a failure reloads the list, which shows what the mailbox really holds,
  and himalaya's error is shown. While several actions are running the list isn't reloaded, so it doesn't jump
  back; the last one to finish reloads it.
- **The reader lays out its own text, not Markdown in the window**: nvim wraps a line by its full width, the
  hidden address of a concealed link included, so the Markdown reader broke lines early next to links, and a
  quote needed `>` on every line. Laid out by `messages/markdown.lua` and `wrap.lua`, as Slack's reader is, the
  text keeps its indent and a quote's bar on every line and a link's address stays beside the line for `gx`.
  pandoc writes GitHub's Markdown without raw HTML and `--wrap=none`, so a paragraph is one line and a `<br>`
  a line ending in `\`. The reader keeps the `markdown.himalaya` filetype for lualine, with markdown's
  highlighting stopped.
- **Plain-text mail keeps its lines**: joining them would reflow a paragraph but also run a signature, an
  address or a hand-made table into one line; mail programs wrap at 72 columns, within the reader's 80. Only
  `format=flowed`'s soft breaks (a line ending in a space) are joined.
- **`:w` asks before it sends**: writing is where you save; a send that can't be taken back gets a question.
