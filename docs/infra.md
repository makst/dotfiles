Infrastructure
===

What runs on the infrastructure, by team: `cmd+i` opens a picker of the teams, then a team's services with
their health, then a service's pods and resources, and from any of them its logs, a shell, Argo CD, its
metrics, its repo or an agent that looks into it. A row of tabs on top picks the environment the whole list
shows (`stg`, `prod`, …), and `[` / `]` switch it. Behind it, `catalog` lists every service
deployed through Argo CD with the GitHub team that owns it, in one file the picker reads at once.

What it is
---
- **Argo CD's applications are the list of what runs.** Each one is a Kubernetes object in the cluster Argo CD
  runs in, so `kubectl` reads them all in one call, with no Argo CD login: where the service is deployed
  (cluster, namespace), whether it is Healthy and Synced, the chart version, the last deploy, and every
  resource it manages (Deployment, database user, Pub/Sub subscription, VirtualService, …). Reading them only
  needs kubectl read access to that cluster, which is easier to get than the Argo CD API when its web UI sits
  behind a single sign-on proxy.
- **The owner comes from CODEOWNERS.** An application's Helm values live in a GitHub repo (the source with
  `ref: values`, or its only git source); `catalog` reads that repo's CODEOWNERS and takes the last line whose
  pattern matches the values' folder, as GitHub does for a pull request's reviewers. A repo without CODEOWNERS
  leaves its services with no team; the picker lists them under "no team".
- **One file, made ahead.** `catalog` writes `~/.local/state/infra/catalog.json` (layout in the script's top
  comment, `config/infra/catalog`), every 15 minutes from a LaunchAgent (`setup_infra`); the picker opens at
  once instead of asking the cluster and GitHub each time. A run takes a few seconds; a failed one keeps the
  last good file and leaves the reason in `error` next to it.
- **Live where it matters.** A service's pods, the logs and the previews of pods and resources come from
  kubectl at the time, in the service's own cluster, through the context `infra.json` gives it.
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
       "<Argo CD's name for a cluster>": { "env": "prod", "context": "<its kubectl context>", "grafana": "<…>" }
     },
     "urls": {
       "argocd": "https://<argo-cd-host>/applications/argocd/{app}",
       "metrics": "https://<dashboard-host>/…?cluster={cluster.grafana}&namespace={namespace}"
     }
   }
   ```
   A cluster Argo CD deploys to that isn't listed keeps its own name as the environment; Argo CD's own
   (`in-cluster`) gets `argocd.context`. In `urls`, `{app}`, `{name}`, `{env}`, `{cluster}`, `{namespace}`
   and `{project}` are the service's; `{cluster.<field>}` is any other field of its cluster's entry, for a
   dashboard that names clusters its own way.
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
| `t` | follow the logs, each line marked with its pod: of every pod of the service's workloads (Deployments, Rollouts, StatefulSets, DaemonSets); on a workload's line, of its pods only; on a pod, of that pod |
| `s` | a shell in the pod, or in the first running pod of the workload or the service |
| `o` | the service in Argo CD's web UI (`urls.argocd`) |
| `m` | the service's metrics dashboard (`urls.metrics`) |
| `c` | the tmux session of the repo with its values (its clone among zoxide's directories) |
| `f` | an agent (`agent`, in that clone) that looks into the service, told where it runs and to change nothing |
| `R` | run the catalog again, then reload the list |
| `ctrl+/` | the preview: a team's services; a service's state, resources and pods; a pod's last log lines; a resource as YAML |

`t`, `s`, `c` and `f` act on the line's service anywhere below the teams; `t`, `s` and a resource's manifest
open a new tmux window in the session the picker opened from, where `ctrl+c` stops the logs and leaves a
shell. What a key can't do (no workload, no running pod, no url) is said in tmux's message line for 4 seconds
after the popup closes.

Commands
---
| Command | What it does |
|---|---|
| `~/.config/infra/infra` | the picker, outside the popup; arguments go to fzf |
| `~/.config/infra/catalog` | reads the applications and owners now, writes the catalog and prints its path |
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
| The catalog | `~/.local/state/infra/catalog.json` | one entry per application: service, env, team, health, sync, version, last deploy, repo and folder, resources |
| The last failure | `~/.local/state/infra/error` | `<date> <time> <reason>`, there only while the last run failed; `check_mac` reports it |
| The LaunchAgent's errors | `~/.local/state/infra/catalog.log` | what a run printed to stderr |

To look out for
---
- `kubectl: … Forbidden` or a timeout: your account can't read the applications in that cluster; the
  cluster's admins can grant read access to `applications.argoproj.io` in Argo CD's namespace.
- `kubectl auth can-i` may itself be forbidden where reading works: try the `get` instead.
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
- `t` and `s` name no container: kubectl takes each pod's first, or the one its
  `kubectl.kubernetes.io/default-container` annotation names. A service's workloads differ in their containers,
  so one name for all of them fails on the others.

Decisions
---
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
- **kubectl logs, not stern**: `kubectl logs -l … --prefix` follows every pod of a workload already; a service
  with several gets a kubectl each, in one window.
- **No database key**: what a service's database is and how to reach it differs from one setup to the next
  (Cloud SQL through IAM, a proxy, a console); the resource list shows a service's database user, and its
  manifest names the instance.
