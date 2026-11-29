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
- **Writes are queued.** On a synced account, `flag add`, `message move` and `message send` change the store
  at once and answer `queued`; the next sync carries them to the server (a sent message is delivered then, and
  its copy lands in Sent). `himalaya pimdir queue list` shows what is waiting.
- **nvim's mail runs the sync.** While a list of a synced account is open, nvim runs `neverest sync` every
  minute and about a second after each action, and reloads the lists when it brought something in
  ([himalaya](himalaya.md#reading-from-a-store)). Nothing runs while mail is closed, so there is no daemon.
- **One account at a time, Posteo first.** Gmail stays on live IMAP for now; himalaya
  ([himalaya](himalaya.md#reading-from-a-store)) says which accounts read a store.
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
4. `neverest account check -a posteo`: it probes IMAP and SMTP.
5. `neverest init -a posteo` once: it prepares the store. A sync of an account that wasn't initialised is
   refused.
6. `neverest sync -a posteo`: the first sync, the last 365 days of every folder (a minute or so for a big
   account; the next ones take about a second). `neverest sync -a posteo --dry-run` says what it would do.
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
| `himalaya pimdir queue list --json` | what is queued for the next sync, what is parked and what the server refused |

Config
---
| Part | Where | What it does |
|---|---|---|
| `neverest` formula | `Brewfile` (tap `pimalaya/tap`) | the CLI |
| shared settings | `config/neverest/config.toml`, linked as `~/.config/neverest/config.toml` | per account: its store folder, the last 365 days, the IMAP and SMTP servers |
| this Mac's logins | `~/.config/dotfiles/neverest.toml` (from `config/machine/neverest.toml`), linked as `~/.neverestrc` | the address of each synced account and where its password is in the Keychain (`security find-generic-password -s himalaya-<account> -w`) |
| the stores | `~/.local/state/neverest/<account>`, the folder readable by you only | the mail itself; made by `setup_neverest`, filled by the first sync |
| `setup_neverest` | `zsh/functions/neverest.zsh` | the links and the folder; it never connects to a server |
| the check | `checks/syntax.zsh`, "neverest config has only known keys" | `neverest account list` on the shared file, which needs no logins |

To look out for
---
- `unknown field …`: neverest refuses a file with one key it doesn't know, a `store.root` outside an account
  included. `neverest account list` shows the error.
- A sync of an account that was never initialised is refused: `neverest init -a <account>`.
- The store holds your mail unencrypted, as a folder of files. It is readable by you only and stays on this
  Mac; FileVault is what protects it at rest.
- Only the last 365 days are on this Mac. Older mail is on the server: point the account back at IMAP to
  find it ([himalaya](himalaya.md#reading-from-a-store)).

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
- **Logins in the machine file**, as himalaya's: the address is per person, the servers are per provider.
