slack
===

Slack from the terminal: what's unread, channels, threads and searches read and answered in nvim, and scripted
from the shell, all through the slackcli CLI.

What it is
---
- **slackcli is the Slack tool.** One command per action (`slackcli conversations unread`, `conversations read`,
  `messages send`, `search messages`), `--json` on every one; `--workspace <name>` picks a workspace, the
  default one answers without it. Scripts, agents and nvim all use it, so each workspace is logged in to once.
- **It logs in as you, without a Slack app.** A workspace that only lets in apps an admin approved leaves no
  way to make a token of your own, so slackcli uses the session of a browser you sign in to (the `xoxc` token
  and the `d` cookie the Slack web app uses). It sees what you see and acts as you. That isn't an API Slack
  offers to other programs: it can change, and a session ends when you sign out or change your password. Check
  that your workspace's rules allow it before using it there (see [To look out for](#to-look-out-for)).
- **nvim is where you read and write.** `slack` in the shell, `:Slack` or `;#` opens a list in a tab of its
  own: a view (what's unread, the triage list, threads, …), a channel, a search or the messages saved for
  later (Later), one message per line, narrowed by the filters you switch on in the sidebar. Enter opens the
  message's thread in the reader below it; `r` answers in the thread, `c` writes in the channel.
  The reader lays a thread out as Slack does: each message under a line with the sender's initials, name and
  day and time, its text indented under the name and wrapped at 80 columns, then what it shares or previews (a
  shared message, a link's preview, a bot's card) as a quote behind a thin bar with who posted it, its files
  (`gf` opens the whole thread's in yazi) and its reactions; a `2 replies ───` line, then the replies
  indented behind a bar. Slack's `*bold*`, `_italic_`, `~struck~` and code are drawn with the markup gone, a
  link shows only its label, underlined (`gx` opens it), `:wave:` shows as the emoji (a workspace's own emoji
  stay `:name:`), and an app slackcli can't name is `App`. A bullet's or an emoji's wrapped lines go on under
  the text after it; the window's bar names the channel and the thread, and which message of the list it is.
  A list row starts with a gutter of four columns as in mail's list, so the two line up: `` (a paperclip) in
  the third when the message has files (mail's `•` unread and `*` flagged have no counterpart: slackcli's
  messages say nothing of being saved or of a channel's read position). Then the time, the channel (dim; 16
  columns, 24 in a wide window; a name too long for it drops the words it shares with another channel in the
  list, `#…operations-backend`), the sender (`Penelope C.`, a handle as a name: `Justyna K.`; an app slackcli
  can't name: a gear and `App`), the message on one line with its markup drawn and its line breaks as `·` (a
  bot's message, or one that is only a link, starts with its card: Rootly's alert, a link's title) and, when
  it has replies, `↳ 12` at the end. Each sender's name is in a colour picked from the name, after two
  initials in the same colour (not in a channel's own list), and a bot's row is dim all through. Where most
  days have one message (a quiet channel), the day goes in the row in place of the gutter and is left out
  where the row above has it; elsewhere each day has a bold line with a dim rule above its first message, and
  a blank line above that (`Today`, `Yesterday`, then `Thu 27 Nov`; in a thread only when it spans days).
  Reactions are chips, yours underlined in the accent; the list leaves them out. The message under the cursor
  has a green bar in the sign column (all its lines, in the reader), the status line shows the mode, the
  list's name and `● ok`, `refreshing…` or the last error, and the focused window's bar is in the accent, the
  other one dim.
  A sidebar on the left of the tab lists the *Filters* (switches such as `● DMs` and `○ mentions`, narrowing
  whatever list is open), a *Triage* section (what `inbox_triage` left, by group, the todo view, and `Waiting`:
  your messages nobody answered yet), the
  *Views* (the other views: `unread`, `threads`, `saved`, …) and the channels and DMs that have unread messages,
  each with a count in bold on the right (the number of unread messages, `3+` when more are unread than were
  read, `•` when Slack only says there are some, `@1` in orange for mentions of you; a DM with mentions shows
  only the `@1`). Three or more unread channels whose names start with the same word (`#alert-…`, `#ext-…`) have
  a section of their own, named for the word, their entries without it. `o` puts a section of conversations in
  its next order and `g/` narrows it by text. The header names the workspace; a
  section folds with `za`, and the entry of the list on the
  right has the green bar. `,e` shows and hides it. Only the focused bar is a filled block: counts and
  initials are coloured text, so the one colour that stands out is a mention.
  `config/nvim/lua/user/slack` is a thin layer: every list and action is a `slackcli --json` command, so nvim
  shows what Slack has; only the conversations `;#` lists are kept, as listing them takes minutes.
- **The keys are mail's.** The same action has the same key as in [himalaya](himalaya.md#keys): `e` done, `s`
  a task (for later), `U` unread, `r` reply, `g/` search, `]]` the next message. Going through what's unread is
  going through an inbox: one key per message, and `]]` goes on to the next one.

Once per Mac
---
1. `setup_brew` (`brew bundle`) installs slackcli from its tap. Homebrew refuses while the Command Line Tools
   are out of date: update them in Software Update first.
2. In Firefox, open the workspace (`https://<workspace>.slack.com`) and sign in. Open the developer tools
   (`cmd+opt+i`), Network tab, and type the workspace's name in its filter; click around in Slack until
   requests show.
3. Right-click a request to `<workspace>.slack.com/api/…` (`client.counts`, `conversations.history`; an
   Enterprise Grid org's `<org>.enterprise.slack.com` works too): Copy Value → Copy as cURL. Not one to
   `edgeapi.slack.com`: slackcli takes the workspace from the request's host, and fails with a 404 there.
4. `slackcli auth parse-curl --from-clipboard --login --secret-backend keychain`: slackcli takes the session
   (the `xoxc` token and the `d` cookie) out of the request and keeps it in the macOS Keychain (service
   `slackcli`) instead of a plain file. Steps 2–4 again for each further workspace.
5. `slackcli auth list --check`: each workspace and `ok`. `slackcli auth set-default <workspace>` picks the
   one `slack` opens first.

Going through what's unread
---
1. `slack` in the shell, `:Slack` in nvim, or `;#` and `★ <workspace>  unread`: the unread messages, the
   newest first, as every list here is (mail's too).
2. The sidebar says where to look first: the Filters; the Triage, when `inbox_triage` last ran (`sorted
   14:02`), a group per kind that has conversations (*mark read*, *tasks*, *you decide*, *not sorted yet*) with
   how many, Enter on one opening the `triage` list with the cursor on that group's first row, `todo` (no
   count) and `Waiting` ([Waiting on others](#waiting-on-others)); the Views, with how many unread
   conversations each would list; then the unread channels and DMs.
   With several workspaces, every workspace's Filters, Triage and Views come before the channels. `C-w h` goes
   into it, Enter on a view or conversation opens it as the list on the right (the list takes the focus), `R`
   reads the counts again, `,e` hides it.
   The Filters are switches: `○ DMs` is off, `● DMs` on (bold). Enter on one switches it, and the list on the
   right shows only what the filters leave, staying where it is: the rows it has are hidden or shown at once.
   The cursor stays in the sidebar, so you can switch several in a row. `DMs` (DMs and group DMs) and
   `channels` are one choice, the kind of conversation: switching one on switches the other off. `mentions`
   (conversations that mention you, `@channel` and `@here` included, as Slack counts them) holds on top of
   either. They narrow the unread and `triage` lists, where a conversation is shown whole or not at all, so
   `e` on a row never marks a hidden one read, and a conversation that mentions you comes with all its unread
   messages. A conversation's own list, Later, a search and `threads` show everything, and their bar says
   `(filters off here)`. They stay on when you open another list, until you switch them off, and are off again
   after a restart; each workspace has its own. The list's bar names the ones that are on
   (`3 messages · DMs · mentions`), and its `15 of 74 conversations` counts the conversations they leave.
   An unread list reads 15 conversations. With `DMs` or `channels` on it asks Slack for that kind alone, so
   the 15 are all of that kind: `R` does, and switching the filter does by itself, in the background, when
   the list had left conversations unread or holds the other kind (the bar says `refreshing`).
   A filter's badge is how many unread conversations it leaves by itself (`DMs 1`: one unread DM), the same
   whichever filters are on; what the ones on leave together is the `unread` view's count. The Triage counts
   and the conversations listed follow them too: with `mentions` on only conversations that mention you are
   listed, and with `DMs` on the Channels section keeps its place with a dim `hidden by the filters` (a
   `#alert-` section the filters empty goes).
   Each section of conversations (a word's channels, Channels, DMs) can be ordered and searched. A dim line under
   its header says how: `by mentions first`. `o` on the header or any line of the section switches to its next
   order and wraps: `mentions first` (then by name), `most unread` (the highest count first, mentions and name
   breaking ties) and `name`. `g/` asks for text and narrows the section to the conversations whose name holds
   it, as you type (`Esc` puts the previous text back); the line then reads `by name · /dev`, or `nothing
   matches /dev`. Lower case matches any case, a capital makes it exact. The narrowing stays through refreshes,
   opening a conversation and hiding the sidebar, until an empty `g/` clears it; each workspace and section has
   its own. The order is kept for the next nvim. Filters, Triage and Views have neither: `o` and `g/` only say
   so.
   Enter on the first message: its thread opens below. Then one key per message: `e` done, `r` and `:w` `s` to
   answer in the thread, `s` to do later (saved, then read as `e` marks it), `+` to react (`-` takes it back),
   `]]` to go on or skip it. After `e` or `s` the reader keeps showing the thread
   and the cursor stays, until `]]` ([himalaya](himalaya.md#decisions), "But `e` and `s` stay"); `u` takes the last
   one back.
3. `e` is done with the whole conversation: it's marked read and all its messages leave the list, the older
   ones further down too. Slack keeps one read cursor per channel, so marking one message marks every older
   one as well; read a conversation's messages before pressing `e` on one. Opening a message marks nothing.
4. The first 15 conversations are read (slackcli reads the ones that mention you first); the bar says
   `15 of 74 conversations · 34 messages`, and on its right how many more are unread. `R` after you're done
   (`e`) with some reads the next ones. A list opened again shows its last answer at once, with
   `refreshing…` in the bar until Slack's comes, also the first time after restarting nvim ([the
   cache](#config)), and a list on screen asks again by itself every 5 minutes, the cursor staying on its
   message. A few seconds after nvim starts, each view is asked for in the background, one after another, so
   they are all there when you open them ([which nvims do this](#to-look-out-for)).
5. Narrower: the filters `DMs`, `mentions` and `channels` (step 2); `slack DMs`, `:Slack DMs` or `;#` and
   `○ DMs` open the unread list with that one alone on. `★ threads` lists the threads you follow with unread
   replies, as in Slack's Threads view.

Reading a channel and searching
---
1. `;#` lists every workspace's channels, DMs and group DMs you're in, DMs as `@name` (yours with yourself as
   `@you`) and group DMs as `@` and the names, so typing `@` leaves only DMs. Archived ones are left out (a DM
   with someone who left is archived): they take no new message. Enter opens one, its newest messages at the
   top; `]]` goes to older ones, `[[` back. In the shell, `slack '#deploys'` (quoted: zsh reads an unquoted
   `#` as a comment). The first `;#` takes a few minutes (Slack hands out conversations a few dozen at a
   time); the list is then kept and listed again in the background once a day old.
   In a channel with unread messages, an orange `▲ new ── read ▼` line goes above the newest message you
   have read, and the bar says how many are new; `e` on a message moves it there (`u` back).
2. `g/` searches the workspace in Slack's own language: `from:@ada in:#deploys has:link after:2026-11-01 "a
   phrase"`; from a channel it starts with `in:#channel`. The results are a list of their own, newest first.
   In the shell, `slack deploy failed` searches the default workspace, `slack <workspace> deploy failed`
   another.
3. `s` saves a message for later; `;#` and `★ <workspace>  saved` (or `slack saved`) lists what's there, and
   `e` in it marks one completed; `gc` shows a message in its channel, to see what was said around it, and
   `Ctrl-o` comes back to Later.

Waiting on others
---
What you asked and nobody answered yet, as in mail ([himalaya](himalaya.md#waiting-on-others)).
1. The sidebar's Triage section ends with `Waiting 3 1`: how many of your messages wait for an answer, then, in
   the mentions' orange, how many of them have waited more than 3 days. Enter opens the waiting list (also
   `:Slack waiting`): a row per message, newest first, with how long it has waited (`6d`, `3h`; orange past 3
   days), `@` for a DM or a group DM, `#` for a thread, to whom (the person, the people, the channel) and what
   you wrote.
2. A message is in it when you wrote it in the last 7 days and more than 2 hours ago, in a DM, a group DM or as a
   reply in a thread, it asks something (a `?`, not in a quote or a link), it is the newest such one of its DM
   or thread, and nobody else wrote in that DM or thread after it (a bot doesn't count; in a DM, a reply in a
   thread under your message does).
3. The keys you know: Enter reads its thread; `r` writes the nudge (in a DM, as a new message in it; in a thread,
   in the thread); `p` has the inbox agent draft the nudge, which `r` then starts from, as for a task
   ([himalaya](himalaya.md#working-through-the-tasks)); `e` drops it from the list for good and `u` brings it
   back. `s` and `U` only say which keys the list takes. An answer takes a message off by itself.
4. It is asked in the background every 15 minutes by the nvim that prefetches ([To look out
   for](#to-look-out-for), "Which nvims prefetch"), and on `R` in the list or the sidebar: one search for your
   messages of the last 8 days (`from:<you> after:…`), then one read of each DM or thread not found answered
   before. Opening the list shows that answer, and it is kept in the messages cache, so the count shows at once
   after a start.

Alerts
---
What came in that needs you is told once, without opening nvim's Slack or mail: a macOS notification, and a badge
in tmux's status line while it is unread.
1. What needs you: a Slack DM or group DM message from a person (not a bot), a Slack message that names you
   (`@you`; not `@here`, `@channel` or a group), and mail a person sent to your own address (the orange `•` of
   mail's list: [himalaya](himalaya.md#alerts)).
2. The notification's title says who and where (`Jonas K. in #team-ops`, `Ada L. · DM`, `Ada L. · mail`), its
   text the first line (a mail's subject). Several that come in one answer are one notification, `3 new: Ada L.,
   Jonas K.`, which opens the newest. Clicking it brings tmux to that nvim's pane, its terminal to the front, and
   opens the message: in its channel or DM with its thread in the reader, as `gc` does, or the mail in the inbox
   with the reader on it. Nothing is notified for a message the focused reader already shows.
3. The badge, `@2 ✉1` in yellow on the right of tmux's status line ([tmux](tmux.md#status-bar)), counts the
   alerted messages still unread: Slack's, then mail's. Marking one read (`e`) takes it off, in any nvim; it is
   gone when nothing alerted is unread.
4. Who looks: the nvim that prefetches ([To look out for](#to-look-out-for), "Which nvims prefetch"), after each
   of its answers of unread Slack or inbox mail, and every 5 minutes by itself: Slack's unread conversations
   without the messages (one call), and their messages only when the DMs or mentions changed; mail's newest 200
   inbox mails, as the sidebar's Senders. What was alerted is kept on disk, so a second nvim or a restart
   doesn't alert it again.

Views
---
A view is a list saved under a name: what's unread, a channel or a search; a filter is a switch that narrows
whatever list is open. Both are lines of `~/.config/dotfiles/slack-views.lua`, each Mac its own:
`{ name, workspace, source }`, and a line whose source is `dms`, `channels` or `mentions` is a filter. A new
Mac starts with the views `unread`, `triage`, `todo`, `threads`, `saved` and `scheduled` and the filters
`DMs`, `mentions` and `channels`, each of every workspace. A Mac set up before filters has those same lines, so
its `DMs`, `mentions` and `channels` turned into filters by themselves.
1. `;#` lists the views first, as `★ <workspace>  unread`, then the filters, as `○ <workspace>  DMs`; Enter
   opens a view, or the unread list with that filter alone on. In the shell, `slack DMs` or
   `slack <workspace> threads`; in nvim, `:Slack DMs`.
2. To save one: open the list (a channel, `g/` and a search, or any view), then `gS` and a name. It's added to
   this Mac's `slack-views.lua` as a line, for that workspace. It saves the list, not the filters that are on
   (a source can't hold them); the prompt says which it leaves out.
3. The sidebar lists the filters under Filters and the views under Views, except the `triage` source and the
   view named `todo`, which belong to the Triage section; every view still opens by name (`:Slack <name>`,
   `slack <name>`, `;#`). The counts of the groups are the summary's unread conversations (the last unread
   answer) the filters leave, looked up in `inbox_triage`'s suggestions.
4. To change or drop one, edit that line: `{ name, workspace, source }`, the workspace `'*'` for every one,
   the source what `:Slack` takes; the name is what the sidebar and the bar show:

| Source | Lists |
|---|---|
| `unread` | every unread conversation's unread messages |
| `triage` | the same, grouped by what `inbox_triage` suggested (mark read, tasks, you decide), a conversation's messages together, its reason at the end of its first row; `vip` selects a group for `e` or `s` ([himalaya](himalaya.md#triage)) |
| `dms` | a filter: DMs and group DMs only |
| `channels` | a filter: channels only (switching it on switches `dms` off, and the other way round) |
| `mentions` | a filter: the unread conversations that mention you, with all their unread messages |
| `threads` | the threads you follow with unread replies, one line each (their first message) |
| `scheduled` | the messages waiting to go (`:w`, Later): the ones nvim holds in its queue and, when the login allows (an app token), Slack's own scheduled ones, soonest first, each with the time it goes; `dd` cancels one, `E` edits one nvim holds. A Mac set up before it had this view adds the line `{ 'scheduled', '*', 'scheduled' }` to its own `slack-views.lua` by hand, as for `todo` (that file is never rewritten) |
| `waiting` | your messages nobody answered ([Waiting on others](#waiting-on-others)); in the sidebar as `Waiting`, no view line needed |
| `saved` | Later's to-dos (the `todo` view); the end of a row shows triage's title, ✎ your note and ✉ the agent's draft ([himalaya](himalaya.md#working-through-the-tasks)) |
| `#<channel>`, or a conversation's id | a channel's messages, or a DM's (`gS` saves a DM by its id) |
| anything else | a search, in Slack's language (`g/`) |

Writing
---
1. `r` on a message answers in its thread, `c` writes a new message in its channel, `,#` asks for a
   conversation and writes there.
2. The buffer is the message's text, in Slack's markup (`*bold*`, `_italic_`, `` `code` ``, `>` quotes); the
   bar above it and its status line say which workspace and where it goes.
3. `:w` asks Send, Later, Draft or Cancel. `s` sends it, and the thread in the reader reads itself again. `l`
   sends it later: a short list of times opens, `today 17:00` (only while it is before that), `tomorrow 09:00`
   and `next Monday 09:00`, or type one: `14:30` (tomorrow if it has passed), `tomorrow 8`, `fri 9`, `9pm`,
   `2026-12-24 08:00`. Enter takes the highlighted entry when the words you typed filtered the list to it
   (`mon` then Enter on `next Monday 09:00`), and reads the typed text as a time only when no entry matches.
   Enter puts the message in nvim's queue ([Config](#config)) and the buffer closes; the message line says
   when (`Goes tomorrow 08:00 (to #deploys) · nvim sends it`). The nvim that prefetches ([To look out
   for](#to-look-out-for)) checks the queue every minute and sends what is due, as Send does; one that was due
   while no nvim ran goes as soon as one does, and says so (`sent 2 h late`). The `scheduled` view lists the
   queue: `dd` cancels a message (after a y/N; `u` puts it back), `E` edits its text; a message nvim is
   sending at that moment can't be cancelled or edited, and the message line says `It is being sent now`. `d`
   makes it a Slack draft instead: it waits in Slack's composer and the app's Drafts, to be finished or sent
   from there. Each closes the buffer once it is done. `:q!` drops it.
4. Mentions: type `@` and the menu lists the workspace's people (initials, name, handle), `#` its channels and
   `:` emoji (Slack's, then the workspace's own); Tab or `C-n` steps, Enter takes one. On `:w` (Send or Draft)
   what you wrote becomes Slack's own markup: `@ada`, `@Ada Lindqvist` or `@Ada` (when only one person has
   that first name) a real mention that notifies her, `#deploys` a link to the channel, `@here`, `@channel` and
   `@everyone` Slack's notices. Code, links and addresses are left as they are. A word that matches nobody
   (or two people) stays text, and the question says so: `Send this message?  (@zed matches nobody: stays
   text)`; the buffer shows what you typed either way.
5. `E` on your own message opens the same buffer with its text, mentions turned back into `@ada` and `#deploys`
   (the bar says `edit your message in #deploys`). `:w` asks Save or Cancel (the same words that match nobody
   are noted there); the list and the reader show the new text at once and slackcli's `messages edit` runs
   after. `dd` on your own message asks `Delete your message "first words…"?` (default No) and then deletes
    it: the row leaves, or the reply, at once, and `messages delete` runs after. Deleting can't be taken back
    (Slack has no undo for it), so `u` doesn't bring it back. Someone else's message: the message line says it
    isn't yours and nothing
   is changed.
6. When Slack refuses, the buffer opens again with your text, and the message line and status line say why in
   words (`the conversation is archived, so it takes no new messages (is_archived)`); Slack's code follows.

Keys
---
Everywhere in nvim:

| Key | Does |
|---|---|
| `;#` | pick a view (★), a filter (○, the unread list with it alone on) or a channel, DM or group DM (`@`) of any workspace and list it |
| `,#` | write a new message to a conversation picked from the same list |

In the sidebar (`C-w h`, `;?` lists them):

| Key | Does |
|---|---|
| `Enter` / `l` | open the conversation or view as the list on the right (a section: fold it; a filter: switch it on or off, the list on the right narrowed again where it is, the cursor staying in the sidebar) |
| `o` | the section's next order, wrapping (channels and DMs), kept for the next nvim |
| `g/` | narrow the section by text, live; it stays until an empty `g/` (channels and DMs) |
| `R` | read the counts again |
| `q` | close the tab |

In a list and in the reader (`;?` lists them):

| Key | Does |
|---|---|
| `Enter` | read the message and its thread (list) |
| `]]` / `[[` | next / previous page (list: a search's pages, a channel's older / newer messages), next / previous message (reader) |
| `r` | reply in the message's thread |
| `c` | write a new message in the message's channel |
| `e` | done: in the unread lists, the whole conversation marked read and its messages gone from the list; in a channel, read up to here; in Later, completed. The reader keeps showing it and the cursor stays (`]]` goes on, also from a conversation that left the list); in a search's results there is nothing to mark, and it says so |
| `s` | a task: save for later (a to-do in Later), then mark read as `e` does (in the unread lists the whole conversation; in Later it's only saved); in `triage` the message the suggestion named is saved; the reader keeps showing it and the cursor stays, as after `e` |
| `e` / `s` on a selection | the same for each conversation in it (`vip` in `triage`: a group) |
| `U` | the channel marked unread from this message on; then the next message |
| `u` | undo the last `e`, `s` or `U` (ten deep, while nvim runs): the channel's read cursor goes back to where Slack had it, what `s` saved leaves Later (what `e` completed in Later is reopened) and the rows come back; the message line after each of them says `u undoes` |
| `E` | edit your own message (the list's row, in the reader the message under the cursor): a write buffer with its text, the mentions back as `@name`; `:w` asks Save or Cancel. On someone else's message the message line says so and nothing happens |
| `dd` | in the `scheduled` view: cancel the message under the cursor, after a y/N (the row leaves at once; one from nvim's queue comes back with `u`, a Slack-scheduled one with slackcli's error if Slack refuses). Elsewhere: delete your own message, after `Delete your message "first words…"?` (default No): Slack can't take it back and `u` doesn't undo it. The row leaves the list (the reader goes on to the next message), or the reply leaves the thread. On someone else's message the message line says so |
| `+` | react with an emoji, picked from a list (Slack's emoji and the workspace's own, the usual ones first: 👀 👍 ✅ 🙏 🎉 …); a name typed that matches nothing is sent as it is |
| `-` | take one of your reactions away; with more than one of yours on the message, pick it from a list |
| `g/` | search the workspace |
| `gS` | save the list as a view, for `;#`, `:Slack` and `slack` (not the filters that are on) |
| `go` | open the message in Slack (the app, else the browser) |
| `gc` | the message in its own channel or DM, the cursor on it (a reply: on its thread) and its thread in the reader, to see what was said around it; an older one gets the page that ends with it; `Ctrl-o` comes back to the list (`gc` is nvim's comment operator, of no use in a list) |
| `,n` | in Later (the `todo` view) or its reader: your note on the task, as in mail ([himalaya](himalaya.md#keys)) |
| `e` / `r` / `p` in the waiting list | `e` drops the message from the list for good (`u` brings it back), `r` writes the nudge (in a DM as a new message, in a thread in it), `p` has the inbox agent draft it ([Waiting on others](#waiting-on-others)); `s` and `U` say what the list takes instead |
| `p` | in Later or its reader: the task (on a selection, each one) with its thread to the inbox agent, which drafts an answer; `r` on it then starts from the draft ([himalaya](himalaya.md#working-through-the-tasks)) |
| `P` | in Later or its reader: tell the inbox agent something about this task, as in mail ([himalaya](himalaya.md#keys)) |
| `gf` | the files of the whole thread (the message's and its replies') in yazi, in a tmux window of its own: `j`/`k` go from one to the next with a preview (images and PDF pages drawn), Enter opens one in its app, Space marks several, `q` comes back |
| `gx` | in the reader, open the link under the cursor (its text shows only the label) |
| `R` | read the list again (in the reader: the thread, from Slack) |
| `,e` | show / hide the sidebar (and move into it when showing) |
| `q` | close the reader, or the list and its tab |

In the reader, `r`, `s`, `E`, `dd`, `+`, `-` and `go` act on the message under the cursor, which may be a
reply (`E` and `dd` act only on a message the cursor is on: above the first one they say `Put the cursor on a
message`); `e` and `U` on the list's message. In a write buffer, `:w` sends it or saves it as a Slack draft;
`@`, `#` and `:` open the menu of people, channels and emoji ([Writing](#writing)).

Commands
---
| Command | What it does |
|---|---|
| `slack [<workspace>] [<view> \| <filter> \| <source>]` | what's unread in the default workspace, or another one, a view by name, the unread list with a filter alone on, or a source ([Views](#views)), in nvim |
| `:Slack [<workspace>] [<view> \| <filter> \| <source>]` | the same inside nvim |
| `:Messages clear-cache [slack]` | forget what nvim kept of Slack's messages on disk |
| `slackcli <command> --workspace <name> --json` | any command for that workspace, as JSON; `--help` on each says its JSON's shape |
| `slackcli conversations unread --messages` | the unread messages, a conversation at a time |
| `slackcli conversations read <channel> [--thread-ts <ts>]` | a channel's messages, or one thread |
| `slackcli messages send --recipient-id <channel> --message <text> [--thread-ts <ts>]` | post, or answer in a thread |
| `slackcli messages draft --recipient-id <channel> --message <text> [--thread-ts <ts>]` | the same as a draft in Slack's composer |
| `slackcli messages list-scheduled` | Slack's own scheduled messages (an app token), listed in the `scheduled` view next to nvim's queue; `delete-scheduled <id>` cancels one. Later doesn't use `schedule`: nvim sends the queue with `messages send` |
| `slackcli users list --status active` | the people `@` completes and turns into mentions (`<@U…>` in the text you send) |
| `slackcli search messages <query>` | messages matching a query, as `g/` takes it |
| `slackcli auth list --check` | the workspaces logged in to, and whether each session still works |

Config
---
| Part | Where | What it does |
|---|---|---|
| `slackcli` formula | `Brewfile`, from the `shaharia-lab/tap` tap | the CLI, a native arm64 binary |
| this Mac's views and filters | `~/.config/dotfiles/slack-views.lua` (from `config/machine/slack-views.lua`) | the views and filters, one `{ name, workspace, source }` per line (a filter: the source `dms`, `channels` or `mentions`), read by nvim's Slack each time and added to by `gS`; until it's there, nvim reads the repo's starting set. Which filters are on is kept in memory only, per workspace |
| `;#`'s conversations | the messages cache, `~/.cache/nvim/messages/slack/<workspace>/` | written by `chat.lua` through `user/messages/cache.lua`, directories mode 700, files 600, one file per key: `conversations` (what `;#` lists, kept a day), `list:<kind>:<key>` (each list's last answer, first page), `names` (who the user ids are, and who each DM is with: a person no answer named, as Later's carries no users, is asked of Slack once with `users info`, a DM's person with `conversations members list`), `summary` (the sidebar's counts, and each unread conversation's read cursor for the new line), `waiting` (the waiting list's rows, when they were asked, and the messages found answered, so each is read once) and `thread:<channel>:<ts>` (each thread read, with the reply count and newest reply the list knew); and a folder per thread whose files `gf` downloaded, `files/files_<channel>_<ts>-<hash>/` (mail's attachments go in `~/.cache/nvim/messages/mail/<account>/files/`); `:Messages clear-cache slack` empties it, and so does deleting the directory |
| alerts | `config/nvim/lua/user/messages/alerts.lua`, `~/.local/state/nvim/messages/alerts.json`, tmux's `@inbox_alerts` | shared with mail: which messages are new to alert, the notification (`terminal-notifier`, as `config/agent/hooks/notify.sh` sends one) and its click, and the badge; the file keeps what was alerted for 7 days and whether it is still unread, and its top comment describes it; `@inbox_alerts` is read by `status-right` in `config/tmux/tmux.conf`. Slack's part is `alert_slack` and `alerts_scan` in `chat.lua` |
| who is waiting on you, the watching nvim | `config/nvim/lua/user/messages/waiting.lua`, `watch.lua` | shared with mail ([himalaya](himalaya.md#config)): which of your messages wait, the waiting lists' rows and the sidebar entry, what `e` drops (`~/.local/state/inbox-tasks/waiting/`); the nvim that asks for it every 15 minutes (Slack's part is `ask_waiting` in `chat.lua`) |
| prefetch | `config/nvim/lua/user/slack/config.lua`, `vim.g.slack_prefetch` | `true` (the default) asks Slack for this Mac's views in the background five seconds after nvim starts or opens its first list (with `slackcli` installed and a workspace logged in), in the nvims that [To look out for](#to-look-out-for) lists; `false` only asks when a list is opened |
| the people | the messages cache, key `users` | `slackcli users list`'s active users (`id`, `name` the handle, `real_name`), asked the first time a write buffer opens and again once a day old; what `@` completes and `:w` turns into mentions |
| the Later queue | `~/.local/state/nvim/messages/slack-later/<id>.json` | one file per message `:w` then Later queued (directory mode 700, files 600): `{ id, ws, channel, thread_ts, text (mentions made), at (Unix seconds), where, created }`; written by `user/slack/later.lua` (its top comment says how), sent by the nvim that prefetches when `at` has come (`<id>.sending` while one nvim sends it) and removed once it went or was cancelled; `u` after `dd` writes it again |
| the logins | the macOS Keychain (service `slackcli`) with `--secret-backend keychain`, else `~/.config/slackcli/workspaces.json` | each workspace's session and which is the default, written by `slackcli auth`; not in the repo, and nothing to link |
| `slack` | `zsh/functions/slack.zsh` | `nvim +Slack` |
| nvim's Slack | `config/nvim/lua/user/slack/` | `chat.lua` the lists, reader and writing; `later.lua` the times Later offers and reads (pure) and its queue of messages on disk; `mentions.lua` what you type as Slack's markup and back (`@ada` as `<@U…>`, `#deploys` as `<#C…>`; pure); `complete.lua` the write buffer's menu of people, channels and emoji, a blink.cmp source (`user/lsp/blink/config.lua`); `filters.lua` the filters' part that asks nothing: which sources are filters, which lists they narrow, whether a conversation is left, what a switch turns on and off, which kind an unread list asks Slack for; `mrkdwn.lua` Slack's markup as styled text for them; `emoji.lua` Slack's emoji by name, generated from iamcal/emoji-data (its top comment has the command); `keymaps.lua` the keys; `config.lua` `:Slack` and the colours (`SlackReaction`, `SlackReactionMine` for the chips, `SlackLink`, `SlackBold`, `SlackItalic`, `SlackStrike`, `SlackCode`, `SlackQuoteBar` for the reader's text, links to the `Messages*` groups mail's reader uses too, `SlackMention` in the accent, `SlackNew` a channel's new line in the mentions' colour, the rest links to the theme's groups) |
| how messages look | `config/nvim/lua/user/messages/` | shared with mail: `markdown.lua` mail's Markdown as styled text (mrkdwn.lua's shape); `wrap.lua` lays styled text out in lines of a width, with an indent or a quote's bar on each; `cache.lua` the messages cache (`get`, `put`, `folder`, `clear`; its top comment says what it writes); `files.lua` a message's files in yazi (`gf`); `triage.lua` the `triage` view's groups, `ip` / `ap` and what `e` / `s` tell `inbox_triage` ([himalaya](himalaya.md#config)); `look.lua` the initials, day lines, current-message bar, status line (a lualine extension, listed in `lualine.lua`) and winbar focus; `config.lua` the colours `MessagesAvatar1`–`6` and `MessagesName1`–`6` (made from the theme's red, yellow, green, cyan, blue and magenta), `MessagesQuiet` (times, bots, the day lines' rule: the comment colour without italics), `MessagesBar`, `MessagesBold`, `MessagesItalic`, `MessagesStrike`, `MessagesCode`, `MessagesLink` (underlined in the accent) and `MessagesQuoteBar` for both readers' text, `MessagesDay` (bold, the text colour), `MessagesDayRule`, `MessagesWinBar`, `MessagesStatus*`, `MessagesSide*` and `MessagesBadge*` for the sidebar |
| the sidebar | `config/nvim/lua/user/messages/sidebar.lua`, `keymaps.lua` | the window on the left (30 columns, manual folds), its keys, and the orders and searches of its sections, shared with mail; Slack's part is at the end of `chat.lua`'s lists: which views and conversations, the counts, and what each order sorts by |
| the sidebar's orders | `~/.local/state/nvim/messages/sidebar.json` | written by `user/messages/sidebar.lua` when `o` changes a section's order, shared with mail: `{ "slack": { "<section key>": "<order>" } }`, the key naming the workspace and the section; read at first use, a missing or broken file meaning every default. The search text is kept in memory only |

To look out for
---
- **Names come a little after the list** the first time a list shows people no answer named yet (Later's): each
  is asked of Slack once, one after another (about a second each), and kept in the cache, so the list shows
  ids (`U0…`, `#D…`) for a few seconds, then names, and names at once from then on. A person Slack refuses to
  show stays an id until nvim starts again.
- **`gf`'s files stay on disk**, in `~/.cache/nvim/messages/slack/<workspace>/files/` (private to you: mode
  700), so a second `gf` opens at once and only fetches files posted since; `:Messages clear-cache slack`
  removes them. Files Slack only links to (Google Drive and the like) and deleted ones aren't downloaded. Images
  are drawn only when nvim runs in tmux, as for mail ([himalaya](himalaya.md#to-look-out-for)).
- A work workspace's rules may forbid a tool that logs in with your browser session instead of an approved
  app, and its security team can see the session in use from another program. Ask first; with an app an admin
  approves, `slackcli auth login --token xoxp-…` logs in the supported way, and nvim's Slack works the same
  (except for Later, `s`, and the unread list, which need the browser session).
- The session is Firefox's own: signing out of Slack in Firefox, clearing its cookies, changing your password
  or an admin ending it ends slackcli's too, and every command then fails, its error saying auth_failed. Copy
  a request again ("Once per Mac", steps 2–4); the new session replaces the old one.
- What you copy in step 3 is a live session: paste it only into slackcli, don't keep it in a file, and clear
  the clipboard after (`pbcopy < /dev/null`).
- Unread thread replies aren't in the unread list, and `e` can't mark them read: Slack keeps a read state per
  thread, which slackcli can't change. The Threads view in Slack shows them.
- Mentions are made by nvim, not by slackcli: its help says nothing of resolving `@name`, so the text goes out
  as `<@U…>`. The people come from `slackcli users list` (the active ones, asked the first time a write buffer
  opens, kept a day), the channels from the list `;#` keeps; a channel `;#` hasn't listed yet (the first
  listing takes minutes) stays text. A mention that Slack renders as plain text instead has not been seen.
- `e` in the threads view only takes the thread off the list: Slack keeps it unread (slackcli can't mark a
  thread read), so it's back after `R`.
- The `mentions` filter keeps a conversation that mentions you with all its unread messages, not only the ones
  with the mention.
- The `mentions` filter narrows what the unread list has read: the first 15 conversations, the ones that
  mention you first, so more than 15 of those wait for `R` after `e`. `DMs` and `channels` ask Slack for
  their kind alone; after `R` with one of them on, the sidebar's counts of the other kind are as old as the
  last answer of every kind (at most 5 minutes with the sidebar open).
- The sidebar's counts are as old as the last unread list or the last 5-minute ask; only the conversations an
  unread list read (the first 15) have a number, the others a `•`. A number stays when the counts are asked
  without the messages (a channel's or a search's tab), until the conversation is marked read, so it can be
  lower than what came since. `e` takes a conversation off the sidebar
  at once. Right after starting nvim they are the last ones it saw, read from the messages cache, and its
  bar says `as of 20:37` until Slack answers (10 s for the counts, up to a minute with an unread list).
- A list updates by itself only while it's on screen, every 5 minutes; `R` asks at once. `;#`'s
  conversations are kept a day: a channel you joined or a DM started since shows after the next listing (or
  after `:Messages clear-cache slack`).
- **Which nvims prefetch**: only one with a UI (not `--headless`) that was started without files and with a
  terminal on stdin (so not `git commit`, `$EDITOR` on a file, `MANPAGER` or another pipe), or that opened a
  Slack list (`slack`, `:Slack`, `;#`), and only one at a time: the first takes the lock file
  `~/.cache/nvim/messages/slack/prefetch.lock` (its pid and time), the others skip the prefetch while it
  stands. A lock of a dead nvim, or older than 15 minutes, is taken over. A list you open while its view is
  being prefetched takes that answer instead of asking again, and a view whose list is open is left out. The
  same nvims keep an eye on mail and Slack in the background (`user/messages/watch`): one of them at a time holds
  `~/.cache/nvim/messages/slack/watch.lock`, renewed each minute while it runs (taken over at once when it quits,
  5 minutes after it was killed), and asks who is waiting on you every 15 minutes; `vim.g.slack_prefetch` doesn't
  turn that off.
- **No alerts while no nvim runs**: they come from the nvim that prefetches, so with every nvim closed nothing
  is told, and the tmux badge keeps its last count until an nvim starts again. Only that one nvim alerts: one
  started with a file, as `$EDITOR` or headless never does, nor another nvim while it runs.
- **macOS Focus silences the notifications** (and so do terminal-notifier's notifications turned off in System
  Settings → Notifications); the badge still counts. Without `terminal-notifier` there is only the badge.
- **An alert is as quick as the look**: up to 5 minutes after the message, or the next answer of an unread list
  on screen in that nvim. A thread reply that names you counts as read once no followed thread mentions you
  (`e` can't mark a thread read).
- **Waiting is read from Slack's search and a `?`**: a message is found only once Slack's search has it (a
  minute or so), an answer elsewhere (another channel, a call, a reaction) leaves it waiting, a question without
  a `?` is never in it; `e` drops one for good. A channel's own message (not a thread reply) isn't followed: in a
  channel, a question to everyone has no one who owes the answer.
- **Messages are kept on disk**, in plain files in the cache directory (private to you: mode 700 and 600), so
  the work messages of every list and thread you opened are there until `:Messages clear-cache slack`.
  Exception to "nothing deletes for good" ([design](design.md#safe-to-try)): `:Messages clear-cache`, and the
  removal of a cache file that can't be read, delete for good, not to the Trash. It is a cache of private work
  messages that Slack sends again, and a copy in the Trash would sit outside the cache's private directory.
- A thread shown from the cache is as old as the list row that opened it: a reaction or an edit made by
  someone else shows after the list reads a newer reply, or with `R` in the reader. The cached thread is shown
  at once, and kept as it is only when the row says (reply count, newest reply) that nothing newer came, in a
  channel or an unread list, where Slack leaves the counts out of a message without replies; a row of a
  search, of the saved items or the threads, or one that is itself a reply, has nothing to compare, so the
  thread is asked for again and replaces the cached one. `-` asks Slack for your reactions first.
- `e`, `+`, `-`, sending, `E` (saving the change) and `dd` change the screen first and ask Slack after; when
  slackcli refuses, the change is undone (the line, the chip, the message, the sidebar entry come back, a
  message you wrote or edited reopens in its buffer) and slackcli's error is shown, so for a moment the screen
  can say something Slack hasn't done yet.
  `U`, `s` and drafts still wait for Slack.
- A draft needs the browser session; with an app token `d` fails.
- **Later needs a running Slack nvim at the time**: the message is held by nvim, not by Slack, so it goes out
  only while an nvim that prefetches runs (the one in [Which nvims prefetch](#to-look-out-for): a UI, started
  without files or on a Slack list; it checks the queue 5 seconds after starting and then every minute, with
  `vim.g.slack_prefetch = false` it doesn't). Quitting the last one leaves the messages queued, and quitting while
  one is due within the hour says so; they go when an nvim next runs. Two nvims never send one message (the
  queue file is moved first by whoever sends it, and its modification time is set to the claim time: a claim
   younger than 10 minutes is never put back in the queue, an older one is an nvim that died). When Slack
   refuses a queued message the error is shown, it stays queued and is tried again after 10 minutes. Slack's
   own scheduling (`messages schedule`) needs an app
  token and fails with a browser session (`unsupported_auth_type`), which is why nvim holds the messages; the
  scheduled view still lists Slack's own when the login allows, and says nothing when it doesn't. The queue's
  files are removed, not moved to the Trash, when a message goes or is cancelled ([design](design.md#safe-to-try)
  exception: private work messages, a copy in the Trash would sit outside the private directory).
- An unread list takes 20–30 s: slackcli waits between calls (at most two at once, 200 ms apart, about
  Slack's own limit) and looks up every conversation's and author's name again each time, about 100 calls for
  15 conversations. The last answer of each list is kept on disk, so after starting nvim the lists show at
  once, and the prefetch asks for the views one after another in the background.

Decisions
---
- **The reader wraps its own text, not Markdown in the window**: nvim wraps a line by its full width, the
  hidden address of a concealed link included, so a Markdown reader broke lines in odd places, and a quote
  needed `>` on every line. Laid out by `wrap.lua`, the text keeps an indent and a quote's bar on every line,
  and a link's address stays beside the line for `gx`. The reader keeps the `markdown.slack` filetype for
  lualine, with markdown's highlighting stopped.
- **slackcli over a Slack app of our own**: the workspace this is for only lets in apps an admin approves, so
  no token can be made; slackcli logs in with the browser's session, and takes an app token as well if one
  is ever approved. It's the most complete of the session-based CLIs (unread, threads, Later, search, JSON on
  everything) and comes as a native binary from a Homebrew tap.
- **Mail's shape and keys**: a list, the thread below it and a buffer to write in, as in
  [himalaya](himalaya.md), so going through Slack is going through mail and nothing new is learnt. A message
  is a line, as in mail, rather than a chat window: the job is catching up and answering, not chatting live,
  which the Slack app does better.
- **Alerts from the nvim that prefetches, not a daemon**: it already asks Slack and the inbox, so the alerts
  cost almost nothing more, and nothing runs when no nvim does, as with mail's sync
  ([himalaya](himalaya.md#decisions)). Slack's own notifications would do it for Slack, but not jump to nvim,
  and they need the app open.
- **No key to jump to the newest alert**: the key that goes to what needs you, `cmd+shift+space`, is the agents'
  ([tmux](tmux.md#keys)); its family is Space ([design](design.md#same-key-every-layer)), whose other
  modifiers are taken (`cmd+space` Spotlight, `ctrl+cmd+space` the emoji picker, `alt+space` AeroSpace), and a
  third modifier on `cmd+shift+space` would be a key no other layer has. A letter of its own would start a
  family of one. The click does the jump, and the badge says when to open `slack` or `inbox`.
- **Waiting on others from the search, one read per message**: Slack has no "unanswered" filter, and Later
  holds what others asked of you, not what you asked of them. Your own messages come from one search, and only
  those that ask, in a DM or a thread, are read further; one found answered is never read again, as an answer
  stays. A list in the Triage section, with the keys every list has, rather than a view: what is done there
  (nudge, or let go) is answering, which `r` and `e` already say ([himalaya](himalaya.md#decisions)).
- **Orders and a search for the sidebar's conversations**: in a big workspace the unread channels run to dozens,
  and what to open first changes: the mentions, the busiest, one name. `o` and `g/` change a section in place and
  keep it, as in mail ([himalaya](himalaya.md#decisions)). There is no `newest` order here: the counts say how
  many messages are unread, not when the newest came, and asking Slack for that per conversation is what the
  sidebar avoids.
- **A sidebar for what's unread, `;#` for any conversation**: a terminal Slack client has a column of
  conversations; here it holds the filters, what triage left (a section of its own, so the first thing to go
  through has its counts), the views and only the channels and DMs with unread
  messages, since `;#` lists every one you're in (900 DMs in a big workspace). Picking one by name stays
  `;#`'s job, in the picker every list here uses ([design](design.md#one-tool-per-job)). The counts are the
  last answer of any unread list, so the sidebar asks Slack for nothing while one is on screen; a channel's or
  a search's tab asks once, for the names and counts without the messages, and again every 5 minutes and on
  `R`. A view's and a filter's badge count conversations (what its list would hold), a conversation's counts
  messages. The
  counts are kept in the messages cache too, since asking for them takes 10 s and an empty sidebar on every
  start was the slowest part of opening Slack.
- **Filters are switches, not views**: a list is a place (the unread or triage list, a conversation) and the
  filters on top of it, as in mail ([himalaya](himalaya.md#decisions)). As views, `DMs` replaced the list;
  as switches, it narrows what you are looking at and stays when you move on. They hide rows nvim already
  has before anything is asked: an unread list takes 20–30 s to ask, and every row carries what the filters
  need (its conversation's kind and mentions from the same answer), so a switch is instant. Slack is asked
  again, for the kind alone, only when the 15 conversations read can't hold all of that kind: narrowing them
  alone showed one DM under a badge of five, and `R` read the same 15 again. `DMs` and `channels` are one
  choice, not two switches: both on meant every kind, so the second switch widened the list. A conversation's
  own list ignores the filters: `mentions` there hid a channel's messages, all of them when the mention was
  an `@channel`. A badge is the filter's own count, so the numbers don't move while you switch. A filter is a view
  whose source is `dms`, `channels` or `mentions`, not a `'*'` mailbox as in mail: Slack's view file has
  already used `'*'` for every workspace, and those three are the only sources that narrow the unread list by
  something each conversation says, so a Mac's own file turned into switches by itself with no edit. Later,
  a search and the threads ignore them: a switch left on mustn't hide a task. They are kept per workspace and
  not across a restart, so nothing stays hidden from yesterday.
- **Views per Mac, as mail's**: a work Mac and a home Mac want different views, and a view of one workspace
  would name it, which the repo can't; so the views are a file in `~/.config/dotfiles` next to mail's, and the
  repo only has the starting set, every view of every workspace (`'*'`).
- **The last answer and the threads kept on disk**: the wait of the first open after starting nvim is the
  slow part (a minute for an unread list), and that is worth plain files of work messages in a cache
  directory only you can read; `:Messages clear-cache` removes them. A thread is asked for again only when its
  list row says there is a newer reply, as one call per thread is what makes reading a long list slow.
- **Views prefetched, one at a time**: slackcli is rate limited, so the views are asked for in a row, never
  together, a few seconds after start so nvim's start-up doesn't change; `prefetch` in `config.lua` turns it off.
- **`dd` asks, `E` doesn't ask twice**: a deleted message can't come back, so `dd` is the one key here that
  asks before it acts (default No), and `u` can't undo it; an edit can be edited again, so it asks only the Save
  question `:w` always asks. They join mail's keys by the verb: `dd` deletes, as in mail (where the trash and
  `u` bring it back), and `E` is Slack's own shortcut for editing; mail has no edit, since a sent mail can't
  be changed.
- **Later picks a time, it doesn't ask for a date**: the three times in the list are what a message waiting for
  the morning, the end of the day or Monday needs; anything else is typed in the words you'd say (`fri 9`),
  which `user/slack/later.lua` reads, one place, with a check. The scheduled messages are a view of their
  own, listed by when they go (soonest first, unlike every other list, which is newest first), because the
  question about them is what goes next.
- **Later sent by nvim, not Slack's scheduler**, because the scheduler is closed to the login this is built
  on: Slack refuses `chat.scheduleMessage` to a browser session, and the workspace only lets in apps an admin
  approves, so no token of the other kind can be made (the same reason as [slackcli over a Slack app of our
  own](#decisions), above). A message held in a file and sent with `messages send`, which the browser
  session can do, gets the same result when an nvim runs at the time, and costs nothing when none does beyond a
  late message. The price is that it needs that nvim; the messages are plain files of private work text in a
  700 directory, like the messages cache, one per message so that moving the file is the lock two nvims
  race for. Slack's own scheduled messages stay in the view for the day an app token exists.
- **Act first, ask after**: `e` and `+` waiting a minute for Slack made the keys feel broken; they change the
  screen at once and undo it, with slackcli's error, when Slack says no.
- **A paperclip for files, not `@`**: `@` marked a message with files in both lists, while everywhere else it
  means a person or a mention (`@1` in the sidebar, `@sean`, `@` in `;#`). The paperclip is a Nerd Font
  glyph, one column like the other marks, so the gutter stays as wide.
- **Keys act at once**: `c` waited a second for vim-abolish's `cr` before the draft opened; every list and
  reader key is bound `nowait` (mail's too), and a check keeps it so.
- **The new line from the read cursor**: an unread list's answer carries each conversation's read cursor
  (`last_read`), kept with the sidebar's counts; for an unread channel without one, `mark-read --dry-run`
  says where the cursor is without moving it. A channel that isn't unread asks nothing.
- **`u` from Slack's own answer**: one stray letter marked a whole conversation read with no way back but
  slackcli by hand. `mark-read` answers with the read cursor it replaced (`previous_last_read`), so `u` puts
  that back exactly, rather than guessing from the list.
- **Nothing marked read on opening**: Slack's read cursor is per channel, so `e` moves it on purpose. Mail
  works the same way now ([himalaya](himalaya.md#decisions)): unread means not handled yet in both.
- **`s` marks read too**: a task lives in Later, not among the unread as well, as a starred mail does.
- **Newest first, and `e` done with a whole conversation**: every list reads like mail's. Marking one message
  read marks the older ones in its channel too, which in a newest-first list are the ones not seen yet, so
  in the unread list `e` says what Slack does: the conversation is done. A thread still reads oldest first,
  as a conversation does.
