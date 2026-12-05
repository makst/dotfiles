Infrastructure
===

What runs on the infrastructure, by team: `cmd+i` opens a picker of the teams, then a team's services with
their health, then a service's pods and resources, and from any of them its logs, a shell, Argo CD, its
metrics, its other web pages (Cloud Console, Firebase, Logs Explorer, Error Reporting), its repo or an agent
that looks into it; and, to learn a service, a card about it and a tutor. A row of tabs on top picks the
environment the whole list
shows (`stg`, `prod`, …), and `[` / `]` switch it. Behind it, `catalog` lists every service
deployed through Argo CD, and what runs on Google Cloud outside Kubernetes (Cloud Functions, Cloud Run, App
Engine, Cloud SQL, Memorystore), with the GitHub team that owns it, in one file the picker reads at once.

What it is
---
- **Argo CD's applications are the list of what runs.** Each one is a Kubernetes object in the cluster Argo CD
  runs in, so `kubectl` reads them all in one call, with no Argo CD login: where the service is deployed
  (cluster, namespace), whether it is Healthy and Synced, the chart version, the last deploy, and every
  resource it manages (Deployment, database user, Pub/Sub subscription, VirtualService, …). Reading them only
  needs kubectl read access to that cluster, which is easier to get than the Argo CD API when its web UI sits
  behind a single sign-on proxy.
- **Google Cloud comes from Cloud Asset Inventory.** One search over the organisation (or a folder or
  project) lists every Cloud Function, Cloud Run and App Engine service, Cloud SQL and Memorystore instance
  in all its projects, with their labels and state, in about 20 seconds. They become services like Argo CD's
  applications: functions by their codebase (the `firebase-functions-codebase` label that `firebase deploy`
  sets), Cloud Run services by their `application` label or name, so the same service in several regions is
  one line; the rest by name. A branch deployment (a name matching `gcp.previews`) folds into the service its
  name starts with, marked Preview. A 2nd-generation function is also a Cloud Run service; it is listed once,
  as the function.
- **The owner comes from CODEOWNERS.** An application's Helm values live in a GitHub repo (the source with
  `ref: values`, or its only git source); `catalog` reads that repo's CODEOWNERS and takes the last line whose
  pattern matches the values' folder, as GitHub does for a pull request's reviewers. A repo without CODEOWNERS
  leaves its services with no team; the picker lists them under "no team". A function's owner is the line for
  a folder named as the function in its project's repo (`gcp.repos`), else that repo's catch-all line; a
  codebase is listed under every team that owns one of its functions. A Cloud Run service with a
  `repository` label gets that repo's catch-all owners. What no CODEOWNERS covers can be named in
  `gcp.owners`.
- **One file, made ahead.** `catalog` writes `~/.local/state/infra/catalog.json` (layout in the script's top
  comment, `config/infra/catalog`), every 15 minutes from a LaunchAgent (`setup_infra`); the picker opens at
  once instead of asking the cluster and GitHub each time. A run takes a few seconds; a failed one keeps the
  last good file and leaves the reason in `error` next to it. When only the Google Cloud search fails (a
  lapsed gcloud login), the file is still written, with the last run's Google Cloud services.
- **Live where it matters.** A service's pods, the logs and the previews of pods and resources come from
  kubectl at the time, in the service's own cluster, through the context `infra.json` gives it. A Google
  Cloud service's members and their state are the catalog's, up to 15 minutes old; its logs come from Cloud
  Logging at the time. A service's preview ends with the last hour's errors from Cloud Logging, for every
  kind.
- **Cloud Logging for every kind.** Each line's logs are one Cloud Logging filter: a k8s service's
  namespace in its GKE cluster (a workload's or a pod's on their lines), a function's name (as the Cloud Run
  service a 2nd-generation one runs on too), a Cloud Run or App Engine service's, a database's or cache's
  instance. `t` follows it in a tmux window, `T` opens it in the Logs Explorer, the preview counts its
  errors, and `f`'s agent is told it.
- **A card per service, to learn it.** `K` has Claude (Sonnet) write a card about the service: what it does
  in the company, what calls it and what it calls, its data, owner, docs and past incidents, then the
  technology under it and the ideas that matter when running it, with links. It reads the catalog, a clone of
  the repo (or its README) and whatever company knowledge tools `infra.json` gives it, and changes nothing.
  The card is written once, in the background, and kept for every environment; the preview shows its first
  part, `K` again opens it whole, which marks the service ✓ learned. The ✓s add up per team, so "go through
  all of them" is a list you can finish. `A` opens a tutor, a read-only Claude that starts from the card.
- **What's this Mac's stays out of the repo**: the kubectl contexts, environment names and the web pages'
  addresses are in `~/.config/dotfiles/infra.json`, made from `config/machine/infra.json` (empty) by
  `setup_machine`.

Once per Mac
---
1. Sign in to gcloud and fetch the clusters' kubectl contexts ([gcloud](gcloud.md#signing-in)): the one Argo
   CD runs in and each one it deploys to. For clusters reached through Connect Gateway:
   `gcloud container fleet memberships get-credentials <membership> --project <fleet-project>` (it also
   switches kubectl to that context; `kctx` switches back).
2. Check that the Argo CD cluster's applications can be read:
   `kubectl get applications.argoproj.io -n argocd --context <context> -o name | head`.
3. Fill in `~/.config/dotfiles/infra.json`:
   ```json
   {
     "argocd": { "context": "<context of the cluster Argo CD runs in>", "namespace": "argocd" },
     "clusters": {
       "<Argo CD's name for a cluster>": { "env": "prod", "context": "<its kubectl context>",
         "project": "<its Google Cloud project>", "gke": "<its GKE name>", "grafana": "<…>" }
     },
     "urls": {
       "argocd": "https://<argo-cd-host>/applications/argocd/{app}",
       "metrics": "https://<dashboard-host>/…?cluster={cluster.grafana}&namespace={namespace}"
     }
   }
   ```
   A cluster Argo CD deploys to that isn't listed keeps its own name as the environment; Argo CD's own
   (`in-cluster`) gets `argocd.context`. `project` and `gke` say where the cluster's logs are in Cloud
   Logging (for Connect Gateway: `gcloud container fleet memberships describe <membership> --project
   <fleet-project>` names it in `endpoint.gkeCluster.resourceLink`); without them a k8s service has no `T`,
   `e` or errors in its preview. In `urls`, `{app}`, `{name}`, `{env}`, `{cluster}`, `{namespace}`
   and `{project}` are the service's; `{cluster.<field>}` is any other field of its cluster's entry, for a
   dashboard that names clusters its own way.
   For Google Cloud, add a `gcp` block (it needs `gcloud`, signed in, with read access to Cloud Asset
   Inventory, `roles/cloudasset.viewer`, on the scope):
   ```json
   "gcp": {
     "scope": "organizations/<id>",
     "projects": { "<project id>": "prod", "<another>": "stg" },
     "previews": "-(feature|fix|docs)-.*$",
     "repos": { "<project id>": "<owner>/<repo of its functions>" },
     "github_owner": "<owner>",
     "owners": { "<service>": "<team>" }
   }
   ```
   Only the projects in `projects` are listed, each in the environment it names (several projects can share
   one); the teams' footer counts the projects the search found that aren't there, so a new one gets
   noticed. `gcloud organizations list` gives the organisation's id. Check the access with
   `gcloud asset search-all-resources --scope=<scope> --asset-types=run.googleapis.com/Service --limit 3`.
   For the cards (`K`), optionally a `cards` block: the model (default `sonnet`), the most one card may cost
   in dollars (default 1), the company knowledge tools the writer may use, read-only ones only (their
   names: ask a `claude -p` to list its `mcp__` tools), and what to tell it about them, which the tutor is
   told too:
   ```json
   "cards": {
     "model": "sonnet",
     "budget": 1,
     "tools": ["mcp__<server>__<search tool>", "mcp__<server>__<read tool>"],
     "prompt": "Start with <tool>: it searches …"
   }
   ```
   Without it, a card comes from the catalog and the repo only.
4. `setup_infra`: links `~/.config/infra` and starts the LaunchAgent, which builds the catalog right away.

Keys
---
In the picker (`cmd+i`, `C-a i`), in normal mode; as in every picker, `/` filters and `jj` stops typing. The
footer lists the keys that work at the level shown: on the teams only `l`, `[ ]` and `R`, the rest once you
are in a team. In a team it also counts the services that run only in other environments (`+3 not in stg`).

```
╭─ infra · prod › fleet ───────────────────────────────────╮
│   1 stg   2 mgmt   3 prod   [ ] switch                   │
│ ❮ / to filter  24/24                                     │
│ ▌ vehicle-api      ● Healthy  2.13.4  2d                 │
```

The tabs are the environments of the catalog, in the order `infra.json`'s clusters name them, with those
whose name starts with `prod` last; the picker opens on the first, so never on prod, where `s` runs a real
shell. The tab shown is filled, in red for a `prod…` one, and the frame's label names it in the same colour.

| Key | Action |
|---|---|
| `[` / `]` | the previous / next environment, on the same team or service where it runs there, else on the level above; the filter is cleared, as on `l` |
| `1`…`9` | the environment by its tab's number |
| `l` / `Enter` | into the team or service, clearing the filter that found it; on a pod, follow its logs; on another resource, its manifest in nvim |
| `h` | back out to the team or the teams, on the line you came from |
| `t` | follow the logs, each line marked with its pod: of every pod of the service's workloads (Deployments, Rollouts, StatefulSets, DaemonSets); on a workload's line, of its pods only; on a pod, of that pod. A Google Cloud service's from Cloud Logging: the last hour's last 50 lines, then every 5 seconds the new ones, each marked with its function or service |
| `T` | the same logs in the Logs Explorer, the last hour, the query filled in |
| `e` | Error Reporting for the service, or the function on its line (a codebase: the project's list); not for Cloud SQL or Memorystore |
| `s` | a shell in the pod, or in the first running pod of the workload or the service |
| `o` | a menu of the line's web pages, a letter each, `o` again for the first: Argo CD (`a`, `urls.argocd`) for a k8s service, the Cloud Console (`m`) for a Google Cloud one; also the metrics, the Firebase console (`f`, functions), the service's address (`u`, Cloud Run), the Logs Explorer (`l`), Error Reporting (`e`) and the repo (`r`) |
| `m` | the service's metrics: a k8s one's dashboard (`urls.metrics`), a Google Cloud one's page in the Cloud Console |
| `c` | the tmux session of the repo with its values (its clone among zoxide's directories) |
| `f` | an agent (`agent`, in that clone) that looks into the service, told where it runs and to change nothing |
| `K` | the service's card: the first time, Claude starts writing it in the background (about a minute; the line shows `…`, tmux says when it's there); after that it opens whole in glow, `q` back, and the service counts as ✓ learned |
| `r` | Claude writes the card again (the old one stays until the new one is there, then as `<id>.prev.md`) |
| `A` | a tutor about the service: Claude, read-only, in a new tmux window, in a clone of the repo when there is one; it starts from the card |
| `R` | run the catalog again, then reload the list |
| `ctrl+/` | the preview: a team's services; a service's state, resources, its card's first part, pods and the last hour's errors (how many, the newest three); a pod's last log lines; a resource as YAML |

After a service's name, its card: a green `✓` learned (`K` opened it), a grey `✓` written but not opened yet,
`…` being written. The teams count their learned services (`✓ 3 learned`), and in a team the footer starts
with `✓ 3/27 learned`.

A team's list has a column for each service's kind: `k8s` (an Argo CD application), `fn` (a Cloud Functions
codebase), `run` (Cloud Run), `gae` (App Engine), `sql`, `redis`. A Google Cloud service shows what it is made
of instead of Argo CD's health (`49 functions, 2 failed`, `21 regions, 3 previews`), and `l` lists its members
(functions, regions, previews), the team's own first. Every key but `s` works on them, on the service or one
member. On the teams, the footer counts the Google Cloud projects with services that `gcp.projects` doesn't
list.

`t`, `s`, `c`, `f`, `K`, `r` and `A` act on the line's service anywhere below the teams; `t`, `s`, `A` and a
resource's manifest open a new tmux window in the session the picker opened from, where `ctrl+c` stops the
logs and leaves a shell. What a key can't do (no workload, no running pod, no url) is said in tmux's message
line for 4 seconds after the popup closes.

Commands
---
| Command | What it does |
|---|---|
| `~/.config/infra/infra` | the picker, outside the popup; arguments go to fzf |
| `~/.config/infra/catalog` | reads the applications, the Google Cloud services and owners now, writes the catalog and prints its path |
| `INFRA_CONFIG=<file> XDG_STATE_HOME=<dir> ~/.config/infra/catalog` | the same with another `infra.json`, into another folder: to try a change without touching this Mac's catalog (the picker takes the same two) |
| `jq -r '.services[] \| select(.env == "prod") \| "\(.teams[0] // "-")\t\(.name)\t\(.health)"' ~/.local/state/infra/catalog.json` | what each team runs in prod, and its health |

Config
---
| Part | Where | What it does |
|---|---|---|
| `catalog` | `config/infra/catalog` | builds the catalog; its top comment has the file's layout |
| `infra` | `config/infra/infra` | the picker; its top comment has the keys and the lines' keys |
| `setup_infra` | `zsh/functions/infra.zsh` | links `~/.config/infra`; where `infra.json` names Argo CD's cluster, a LaunchAgent that runs the catalog every 15 minutes |
| `cmd+i` | `config/ghostty/config` → `C-a i` in `config/tmux/tmux.conf` | opens the picker in a popup, at its full height |
| This Mac's clusters | `~/.config/dotfiles/infra.json`, from `config/machine/infra.json` | the Argo CD cluster's context; each deploy cluster's environment name, context and other names; the web pages' url templates |
| The catalog | `~/.local/state/infra/catalog.json` | one entry per application or Google Cloud service: kind, service, env, team, health, sync, version, last deploy, repo and folder, resources (a Google Cloud service's members, with region, state and owners); the projects not listed |
| The cards | `~/.local/state/infra/cards/` | a card per service and kind (`k8s-<name>.md`, `function-<codebase>.md`, …), what its writer was told and said, which ones `K` opened (`learned`), and a line per card written with its cost (`runs.log`); the layout is in `config/infra/infra`'s top comment |
| The last failure | `~/.local/state/infra/error` | `<date> <time> <reason>`, there only while the last run failed; `check_mac` reports it |
| The LaunchAgent's errors | `~/.local/state/infra/catalog.log` | what a run printed to stderr |

To look out for
---
- `kubectl: … Forbidden` or a timeout: your account can't read the applications in that cluster; the
  cluster's admins can grant read access to `applications.argoproj.io` in Argo CD's namespace.
- `kubectl auth can-i` may itself be forbidden where reading works: try the `get` instead.
- `gcloud: … PERMISSION_DENIED` in `error`: the account can't search Cloud Asset Inventory on `gcp.scope`
  (`roles/cloudasset.viewer`); a narrower scope (a folder or project) may work. A lapsed login says
  `gcloud auth login`. Either way the list keeps the last run's Google Cloud services.
- A function under "no team": its project has no `gcp.repos` entry, or the function has no folder line and
  the repo no catch-all; `gcp.owners` names one by its service's name.
- A service with no team: its values repo has no CODEOWNERS. Listing a repo's teams instead needs admin
  rights on it, so `catalog` doesn't try.
- A service with no pods in the list: its cluster has no `context` in `infra.json`, or the login to it ran out
  (`gcloud auth login`). The service's preview (`ctrl+/`) shows what kubectl said, and `t` and `s` say it in
  tmux's message line.
- The popup runs with the tmux server's PATH, as it was when the server started. The picker adds gcloud's
  own bin itself, where kubectl's GKE login plugin is; another login plugin installed after the server
  started needs a tmux restart, or its directory added in `config/infra/infra`.
- `s` opens a shell in a production pod as readily as in staging, and what you type there runs for real.
- `t` on a service without a workload (only CronJobs, or no pods at all) says so: pick one of its pods
  instead.
- `t` on a Google Cloud service asks Cloud Logging every 5 seconds, so lines come in bursts, a few seconds
  late; a lapsed gcloud login shows gcloud's error there and in the preview (`gcloud auth login`).
- `e` filters Error Reporting by the service's name through the page's address; if Google stops reading
  it, the page shows the whole project's errors.
- A card costs real money: about $0.25 and 45 seconds on Sonnet, $0.02 on Haiku (`cards.model`), capped at
  `cards.budget`; `runs.log` keeps each one's cost. Nothing writes cards ahead, only `K` and `r`.
- A card says what its writer found, and can be wrong or out of date: it ends with the day it was written and
  where it looked; `r` writes it again. It says which parts it couldn't check (a denied tool, no clone).
- A list that is open when a card is done keeps showing `…` until it is loaded again (`l`, `h`, a tab).
- The first `A` in a folder asks whether Claude Code may trust it: the repo's clone, or the cards folder for
  a service without one.
- `t` and `s` name no container: kubectl takes each pod's first, or the one its
  `kubectl.kubernetes.io/default-container` annotation names. A service's workloads differ in their containers,
  so one name for all of them fails on the others.

Decisions
---
- **Cloud Asset Inventory, not each product's API**: one search covers every project and kind with labels
  and state in about 20 seconds, where `gcloud functions list` alone took over two minutes for one project.
  It has no state for Cloud Run or App Engine services, so those show where they run, not a health.
- **Only the listed projects**: an organisation holds sandboxes, tests and thousands of Apps Script
  projects; the listed ones each get an environment, and the rest are counted so a new one gets noticed.
- **Branch deployments folded, not hidden**: they are real services that cost and can fail, but listed one
  per line they buried the service they belong to.
- **Owners by the function's folder name, not a CODEOWNERS pattern per function**: a regex per CODEOWNERS
  line and function took a minute for a thousand functions; a lookup by the folder's name takes a second.
- **kubectl, not the argocd CLI or API**: the CLI needs the API, which a sign-on proxy in front of Argo CD can
  block, while the application objects carry everything the catalog needs.
- **CODEOWNERS, not Argo CD projects or labels**: projects are often one per service and carry no team; the
  owners in CODEOWNERS are the ones GitHub already asks for reviews.
- **One picker with levels, not three**: `l` and `h` go in and out as in nvim's file tree and mail's sidebar,
  so the way back is a key, not reopening the popup.
- **One environment at a time, with tabs on top**, not a line per service and environment: with every
  service in stg, prod and mgmt, a team's list was three lines a service, prod and staging interleaved, and
  easy to act on the wrong one. Tabs over a chip in the frame's label (only names the one shown) or the
  prompt (missed outside typing). `[` / `]` and the numbers, as for tmux windows and AeroSpace workspaces.
  fzf can't recolour its frame while open, so prod's red is on the tab and the label.
- **Cloud Logging read every 5 seconds, not `gcloud logging tail`**: the tail needs gcloud's beta component
  and a gRPC library; reading takes about a second and a half and needs nothing more.
- **Google's page addresses in the script, Argo CD's and Grafana's in `infra.json`**: the Cloud Console's and
  Firebase's are the same for everyone; a company's own hosts aren't.
- **`o` a menu, `m`, `T` and `e` straight to a page**: a service has up to seven pages, too many for a key
  each; the ones used most keep one. `o o` opens the first, Argo CD for a k8s service, where `o` used to go.
  `T` is the bigger form of `t`, as `N` of `n`; `e` for errors was free.
- **Cards on the first `K`, not ahead**: a few hundred services × a Sonnet run, mostly for services never
  opened. Written in the background under the tmux server, so the popup stays usable and can close.
- **One card per service, not per environment**: what a service does is the same in staging and prod.
- **The writer can read, not act**: `claude -p` with Read, Grep and Glob, the knowledge tools named in
  `infra.json`, no Bash and no edits, so a card never costs more than reading. ToolSearch stays on: without
  it every MCP server's tools load up front, 500k tokens before the first word.
- **✓ when the card is opened, not when it is written**: learned is what you read, and a grey ✓ shows the
  cards still waiting.
- **`A` for the tutor, not `a`**: `a` lists saved arrangements in `cmd+k`, `cmd+j` and `alt+w`.
- **kubectl logs, not stern**: `kubectl logs -l … --prefix` follows every pod of a workload already; a service
  with several gets a kubectl each, in one window.
- **No database key**: what a service's database is and how to reach it differs from one setup to the next
  (Cloud SQL through IAM, a proxy, a console); the resource list shows a service's database user, and its
  manifest names the instance.
