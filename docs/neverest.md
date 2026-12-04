neverest
===

Mail kept on this Mac: neverest copies an account's mail from its server into a folder, and himalaya reads that
folder instead of asking the server each time.

What it is
---
- **neverest is the sync tool.** `neverest sync -a posteo` makes the account's folder match the server: new
  mail comes in, what you read, flagged, moved or sent here goes out. It is Pimalaya's tool, made by the people
  who make himalaya, and himalaya reads its store directly (a `pimdir` backend).
- **Why: himalaya over IMAP opens a connection for every command.** Listing a mailbox, reading a message and
  each action took 0.3 to 8 seconds, so every key in nvim's mail waited. From the store a list takes about 5
  milliseconds and a message 8. The sync is one connection, about a second when little changed, and runs
  beside the work instead of in front of it.
- **Writes are queued.** On a synced account, `flag add`, `message move` and `message send` answer `queued`;
  the next sync carries them to the server. A flag or a move shows in the store at once (the moved message is
  in its new mailbox, with an id, the flag is set), so lists are right before any sync. A created message, one
  sent or saved to the drafts, has no id and is in no list until a sync: that sync delivers it and files its
  copy in Sent. nvim runs that sync as soon as you send, and says `Queued, sent with the next sync` when it
  couldn't (offline). `himalaya pimdir queue list` shows what is waiting.
- **nvim's mail runs the sync.** While a list of a synced account is open, nvim runs `neverest sync` every
  minute and about a second after each action, and reloads the lists when it brought something in
  ([himalaya](himalaya.md#reading-from-a-store)). Nothing runs while mail is closed, so there is no daemon.
- **Posteo over IMAP, Gmail over its own API.** Gmail's IMAP took more than a minute to list a big inbox and
  timed out, so neverest syncs Gmail through the Gmail API (its `gmail` backend), which reads Gmail's change
  history: the first sync of 90 days takes 15 to 30 minutes, the next ones about a second. The API sends mail
  too, so Gmail has no SMTP, and its login is ortie's OAuth token ([ortie](ortie.md)); a Gmail signed in with an
  app password can't use the API and stays on IMAP. Each label is a folder of the store; Gmail's All Mail isn't
  one, so nvim archives through the API ([himalaya](himalaya.md#reading-from-a-store)). himalaya says which
  accounts read a store.
- **Two config files, merged**, as himalaya's: `config/neverest/config.toml` holds what every Mac shares about
  an account (where its store is, how much mail, the servers); this Mac's logins are in
  `~/.config/dotfiles/neverest.toml`, out of the repo. The passwords are in the macOS Keychain and neverest
  asks `security` for them.

Once per Mac
---
1. `brew bundle` or `setup_brew` for neverest (tap `pimalaya/tap`), then `setup_neverest`, which
   `setup_dotfiles` runs: the two links and the folder for the stores (see [Config](#config)).
2. The password: `security add-generic-password -s himalaya-posteo -a <your address> -w` (it asks for it). It
   is the item himalaya's IMAP login used, so there is nothing new to store when the account moves over.
3. In `~/.config/dotfiles/neverest.toml`, uncomment the account's block and put in the address.
   Gmail needs nothing in it: its login is ortie's, set up first ([ortie](ortie.md#once-per-mac)), and named
   in the shared file.
4. `neverest account check -a posteo`: it probes IMAP and SMTP (Gmail: the API).
5. `neverest init -a posteo` once: it prepares the store. A sync of an account that wasn't initialised is
   refused.
6. `neverest sync -a posteo`: the first sync, the last 365 days of every folder (a minute or so for a big
   account; the next ones take about a second). `neverest sync -a posteo --dry-run` says what it would do.
   Gmail: `neverest sync -a gmail`, the last 90 days of every label but spam, 15 to 30 minutes and about 1 GB
   for a busy work inbox; run it in a shell of its own before switching himalaya over, as nvim would wait on
   it. A folder that fails with HTTP 401 near the end (the token ran out during the long first sync) comes in
   with the next run.
7. himalaya's side, so it reads the store: [himalaya](himalaya.md#reading-from-a-store).

Commands
---
| Command | What it does |
|---|---|
| `neverest account list` | the accounts of the config; also the way to see a config error |
| `neverest account check -a <account>` | probe the account's IMAP and SMTP logins |
| `neverest init -a <account>` | prepare the account's store, once |
| `neverest sync -a <account>` | bring the store and the server level; prints `Account posteo synchronized: N hunks` or `is already in sync`; `--dry-run` changes nothing, `--json` is for scripts |
| `neverest conflict` | list the divergences a sync couldn't merge away |
| `neverest sync --index-only -a <account>` | build the search index (himalaya's `envelope search`, nvim's `g/` and the views read it); a sync builds it under a time limit, so a big store's first index takes several runs |
| `himalaya pimdir queue list --json` | what is queued for the next sync, what is parked and what the server refused |

Config
---
| Part | Where | What it does |
|---|---|---|
| `neverest` formula | `Brewfile` (tap `pimalaya/tap`) | the CLI |
| shared settings | `config/neverest/config.toml`, linked as `~/.config/neverest/config.toml` | per account: its store folder and how far back (Posteo 365 days, Gmail 90), Posteo's IMAP and SMTP servers, Gmail's API backend with ortie's token command and every label but spam |
| this Mac's logins | `~/.config/dotfiles/neverest.toml` (from `config/machine/neverest.toml`), linked as `~/.neverestrc` | the address of each synced account and where its password is in the Keychain (`security find-generic-password -s himalaya-<account> -w`) |
| the stores | `~/.local/state/neverest/<account>`, the folder readable by you only | the mail itself; made by `setup_neverest`, filled by the first sync |
| `setup_neverest` | `zsh/functions/neverest.zsh` | the links and the folder; it never connects to a server |
| the check | `checks/syntax.zsh`, "neverest config has only known keys" | `neverest account list` on the shared file, which needs no logins |

To look out for
---
- `neverest sync` exits 0 when everything is reconciled, 3 when it is but something is left waiting (a parked
  conflict, a send or a queue row it won't retry: `neverest conflict list`, `himalaya pimdir queue list`), and
  4 when it couldn't do it all: the server can't be reached, or another run holds the store (a sync by hand, a
  second nvim). nvim treats 0 and 3 as done (3 with one warning), stays quiet about a busy store and tries
  again a minute later, and warns once when offline.
- `unknown field …`: neverest refuses a file with one key it doesn't know, a `store.root` outside an account
  included. `neverest account list` shows the error.
- A sync of an account that was never initialised is refused: `neverest init -a <account>`.
- The store holds your mail unencrypted, as a folder of files. It is readable by you only and stays on this
  Mac; FileVault is what protects it at rest.
- Only the last 365 days (Gmail: 90) are on this Mac. Older mail is on the server: point the account back at
  IMAP to find it ([himalaya](himalaya.md#reading-from-a-store)).

Decisions
---
- **A sync tool and a store, not a faster himalaya**: the delay is the IMAP connection each command opens, which
  no flag removes. Keeping a copy turns every read into a file read and moves the server's slowness to a sync
  that nobody waits for.
- **neverest, not mbsync or offlineimap**: himalaya has a backend for neverest's store, with the write queue
  built in, and both are made by Pimalaya. mbsync would mean a Maildir and a second config for the same
  account.
- **The store in the state directory**: it holds mail and unsent actions, which a cache folder (that a
  cleaner may empty) mustn't.
- **365 days, every folder**: a list of the inbox needs the recent mail; the year keeps search and the
  archive useful; Posteo's 21 thousand messages across 22 folders don't need to be on this Mac.
- **Gmail through its API, not IMAP**: over IMAP, listing a 58,000-mail inbox to sync it took over a minute
  and timed out (`stream stopped responding after 60s`); the API's change history makes a sync a second. The
  first sync is slower (it reads each mail within the API's quota), once. Its token is the one IMAP used
  (Google's `https://mail.google.com/` scope), so nothing new is asked of the user or the admin.
- **Gmail: 90 days, every label but spam**: a work inbox gets about 8,000 mails in that time, which is what the
  lists, threads and waiting-on-others read; the labels (about 5,000 more, many of them the inbox's mail filed
  under a label too) let `M` file mail as before. Spam isn't read here.
- **Logins in the machine file**, as himalaya's: the address is per person, the servers are per provider.
