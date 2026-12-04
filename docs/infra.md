Infrastructure catalog
===

`catalog` lists every service deployed through Argo CD, with the GitHub team that owns it, its environment,
health and version, and the Kubernetes and cloud resources it runs on, in one file the shell and pickers can
read at once.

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
  leaves its services with no team.
- **One file, made ahead.** `catalog` writes `~/.local/state/infra/catalog.json` (layout in the script's top
  comment, `config/infra/catalog`); what reads it opens at once instead of asking the cluster and GitHub each
  time. A run takes a few seconds; a failed one keeps the last good file and leaves the reason in `error` next
  to it.
- **What's this Mac's stays out of the repo**: the kubectl contexts and environment names are in
  `~/.config/dotfiles/infra.json`, made from `config/machine/infra.json` (empty) by `setup_machine`.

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
       "<Argo CD's name for a cluster>": { "env": "prod", "context": "<its kubectl context>" }
     }
   }
   ```
   A cluster Argo CD deploys to that isn't listed keeps its own name as the environment.
4. `~/dotfiles/config/infra/catalog`, and check the services and teams it lists.

Commands
---
| Command | What it does |
|---|---|
| `catalog` | reads the applications and owners, writes `~/.local/state/infra/catalog.json` and prints its path |
| `jq -r '.services[] \| select(.env == "prod") \| "\(.teams[0] // "-")\t\(.name)\t\(.health)"' ~/.local/state/infra/catalog.json` | what each team runs in prod, and its health |

Config
---
| Part | Where | What it does |
|---|---|---|
| `catalog` | `config/infra/catalog` | builds the catalog; its top comment has the file's layout |
| This Mac's clusters | `~/.config/dotfiles/infra.json`, from `config/machine/infra.json` | the Argo CD cluster's context, and each deploy cluster's environment name and context |
| The catalog | `~/.local/state/infra/catalog.json` | one entry per application: service, env, team, health, sync, version, last deploy, repo and folder, resources |
| The last failure | `~/.local/state/infra/error` | `<date> <time> <reason>`, there only while the last run failed |

To look out for
---
- `kubectl: … Forbidden` or a timeout: your account can't read the applications in that cluster; the
  cluster's admins can grant read access to `applications.argoproj.io` in Argo CD's namespace.
- `kubectl auth can-i` may itself be forbidden where reading works: try the `get` instead.
- A service with no team: its values repo has no CODEOWNERS. Listing a repo's teams instead needs admin
  rights on it, so `catalog` doesn't try.

Decisions
---
- **kubectl, not the argocd CLI or API**: the CLI needs the API, which a sign-on proxy in front of Argo CD can
  block, while the application objects carry everything the catalog needs.
- **CODEOWNERS, not Argo CD projects or labels**: projects are often one per service and carry no team; the
  owners in CODEOWNERS are the ones GitHub already asks for reviews.
