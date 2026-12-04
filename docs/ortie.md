ortie
===

The OAuth login for a mail account that can't use a password: ortie signs in to the provider in the browser
once and hands himalaya a fresh token each time it connects.

What it is
---
- **ortie is the token tool.** `ortie auth get` opens the provider's sign-in page, catches the answer and stores
  a token; `ortie token show` prints an access token, renewed first when the old one ran out. It is Pimalaya's
  tool, made by the people who make himalaya, which runs a command to get its token and nothing more.
- **Why: an organisation can turn app passwords off.** himalaya's Gmail login is IMAP with an app password
  ([himalaya](himalaya.md#once-per-mac)). A Google Workspace whose admin has turned those off leaves OAuth as
  the only way in, and himalaya doesn't do the browser part itself.
- **Only the Mac that needs it uses it.** A personal Gmail keeps its app password and Posteo its password. On
  a Mac without an OAuth client in its file, ortie is installed and does nothing.
- **The token is in the Keychain**, as the item `ortie-<account>`: ortie reads and writes it through
  `security`, so no file holds it.
- **Two config files, merged**, as himalaya's: `config/ortie/config.toml` holds what every Mac shares about a
  provider (Google's addresses, the mail scope, where the token is kept); this Mac's OAuth client and address
  are in `~/.config/dotfiles/ortie.toml`, out of the repo.

Once per Mac
---
1. `brew bundle` or `setup_brew` for ortie (tap `pimalaya/tap`), then `setup_ortie`, which `setup_dotfiles`
   runs: the two links (see [Config](#config)).
2. An OAuth client, which is what Google knows the login as. In the order to try them:
   - **A client of your own**: in a Google Cloud project of the organisation, Google Auth Platform, audience
     Internal, a client of type "Desktop app". Nobody has to verify it and the admin sees what it is. It needs
     a project you may edit.
   - **ortie's ready-made one**: its README has a client for Google, run by Pimalaya. It names the tool
     honestly, but Google hasn't verified it yet, so it shows a warning and an organisation may block it.
   - **A mail app's published client**: some open-source mail apps publish theirs in their source. It works
     where that app is allowed, but Google and the admin see the login as that app, and its makers can change
     it. Check that the organisation's rules allow it.
3. The client's secret: `security add-generic-password -s ortie-gmail-client -a <your address> -w` (it asks
   for it). A secret that is published anyway can go in the file instead, as `client-secret.raw`.
4. In `~/.config/dotfiles/ortie.toml`, uncomment the account's block and put in the client's id and your
   address.
5. `ortie auth get`, in a terminal of your own: it prints a link, you sign in and agree in the browser, and it
   stores the token. A page saying access is blocked means the organisation doesn't allow that client.
6. `ortie account check`: the storage reads, the token is usable and Google's addresses answer.
7. himalaya's side, so it logs in with the token: the OAuth block in `~/.config/dotfiles/himalaya.toml`
   ([himalaya](himalaya.md#once-per-mac)).

Commands
---
| Command | What it does |
|---|---|
| `ortie account list` | the accounts of the config; also the way to see a config error |
| `ortie account show` | one account as loaded, from both files, the secret left out |
| `ortie auth get` | sign in through the browser and store the token; again after a client change or when Google has ended the login |
| `ortie account check` | prove the storage, the token and the provider's addresses |
| `ortie token show -a <account>` | print an access token, renewed when it ran out: what himalaya runs |
| `ortie token inspect` | when the token runs out and whether it can be renewed, without printing it |
| `ortie token revoke` | end the login at Google; `security delete-generic-password -s ortie-gmail` then removes the stored token |

Config
---
| Part | Where | What it does |
|---|---|---|
| `ortie` formula | `Brewfile` (tap `pimalaya/tap`) | the CLI |
| shared settings | `config/ortie/config.toml`, linked as `~/.config/ortie/config.toml` | per account: Google's sign-in, token and revoke addresses, the mail scope only, a login that can be renewed (`access_type = offline`), the token kept in the Keychain as `ortie-<account>` |
| this Mac's client | `~/.config/dotfiles/ortie.toml` (from `config/machine/ortie.toml`), linked as `~/.ortierc` | the OAuth client's id, where its secret is in the Keychain (`security find-generic-password -s ortie-gmail-client -w`), your address as the one to sign in with, the default account |
| the token | the Keychain item `ortie-gmail` | one line of JSON: the access token, the token that renews it, when it runs out |
| himalaya's login | `~/.config/dotfiles/himalaya.toml`, `imap.sasl.xoauth2` and `smtp.sasl.xoauth2` | the address and `ortie token show -a gmail` as the command that prints the token |
| `setup_ortie` | `zsh/functions/ortie.zsh` | the links; it never opens a browser or connects to a server |
| the check | `checks/syntax.zsh`, "ortie config has only known keys" | `ortie account list` on the shared file with a stand-in client, which needs no token |

To look out for
---
- `missing field client-id`: ortie refuses the shared file's account while this Mac's file gives it no client.
  That is every Mac that doesn't use ortie; nothing calls it there.
- `unknown field …`: ortie refuses a file with one key it doesn't know. `ortie account list` shows the error.
- himalaya's error names the token, not ortie: `IMAP AUTHENTICATE XOAUTH2 failed` means the token was
  refused. `ortie account check` says why; `ortie auth get` signs in again.
- An organisation can end the login: a changed password, a session length the admin set, or the client taken
  off its allowed list. The next `ortie token show` fails and `ortie auth get` is needed again, or refused.
- The token opens the whole mailbox, as the app password did. It stays in the Keychain of this Mac; the
  storage command passes it to `security` as an argument, which other programs of yours could see for the
  moment it runs.
- `ortie auth get` needs a terminal and a browser: it can't be run from Claude Code's shell.

Decisions
---
- **A token tool beside himalaya, not the Gmail API**: himalaya's own Gmail backend also needs an OAuth token,
  so it saves nothing, and IMAP keeps nvim's mail the same for every account.
- **ortie, not oama or pizauth**: it is made with himalaya, has Google's settings in its README, keeps the
  token wherever a command puts it (here the Keychain) and runs no daemon.
- **The client in the machine file**: which client a Mac may use is its organisation's matter, and a client
  of the organisation would name it, which the repo mustn't.
- **The mail scope only**: ortie's ready-made settings also ask for calendar, contacts and tasks; nothing here
  reads those.
- **App passwords stay the first choice** where they work: one Keychain item, no client, no browser, nothing
  that runs out.
