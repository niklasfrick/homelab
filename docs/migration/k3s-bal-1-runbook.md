# k3s-bal-1 migration runbook

Execution layer for the plan [`k3s-bal-1.md`](k3s-bal-1.md). The plan says what and why. This runbook says what happens next, who does it, how to verify it, and where we are. It is the **single source of progress**.

## Current position

➡️ **Next: P0.1**
⏳ **Waiting (deferred steps that are due later):** none

---

## Operating rules for the agent

### On start

1. Read this runbook. Find **Current position**.
2. Read the plan sections that the next step links to, plus that phase's Gate and Rollback lines.
3. Scan the [per-app tables](#per-app-tracking) for stage-7 removals that are now due (verified date + 7 days or more).
4. Tell the user where we are, the next step and its owner, and any removals that are due. **Wait for a go.**

### Pace

Do **one step** at a time. After a step is ticked and logged, propose the next step and wait for a go again. Run each step and phase on its own.

### Step ownership

| Owner | Meaning |
| --- | --- |
| `agent` | Repo, code and config changes, kubectl/helm/ansible/just runs, and verification. Implement it, then show the result (diff, command output). |
| `user` | Physical or console work: BIOS, USB installs, DGX recovery image, UDM/UniFi BGP, Cloudflare DNS, TrueNAS UI, Infisical UI, Omni. Give exact instructions, wait for the user to confirm, then verify what you can. |
| `together` | A decision or a review. Prepare the options or the diff, let the user decide, then record the outcome. |

### Confirmation

Before anything irreversible or outward-facing, check the phase's gate, state exactly what will happen, and get an explicit yes. That covers:
- ⚠️ steps
- wiping nodes
- deleting apps or PVCs on zendo
- Ceph teardown
- the DGX reinstall
- DNS changes
- every `git push`

### Git

- Work on branch `migration/k3s-bal-1` in both repos: this repo, and app-settings at `/Users/niklas/git/app-settings`. Create the branch if it is missing.
- Commit and push only after the user approves.
- Keep secrets out of git. Values reference Infisical through ExternalSecrets, and Ansible reads secrets at runtime (see P0.9).
- Argo CD tracks the default branch, so a commit on the branch changes no cluster. P0.3 decides how changes reach the clusters.

### Omni / Talos CLIs

Never run `omnictl` or `talosctl` yourself, because they open interactive browser auth. Give the user the exact command and ask them to run it with the `!` prefix. Do the same for `kubectl` against zendo if it triggers an OIDC browser login (zendo's API goes through Omni).

### Tracking (after every completed step)

1. Tick the step's checkbox (`- [ ]` → `- [x]`).
2. Move the **Current position** marker. Update **Waiting** when a deferred step becomes pending or is done.
3. Append a dated line to the [Session log](#session-log).

For per-app stages, tick the cell in the [per-app table](#per-app-tracking) (☐ → ✅, or `n/a`).

### Stopping mid-step

Log a `partial` line that says what is done, what is not, and the exact resume point (command, file, app). The next session resumes from that line.

### Plan changes

If reality contradicts the plan, stop and ask the user. If they agree to a change, edit the plan doc and log a `deviation` line. Follow the plan exactly as written unless such a change was agreed.

### DECIDE steps

A `DECIDE:` step fills a gap the plan leaves open. Present the options and tradeoffs, and let the user choose. Record the outcome in the plan section the step names, and log it as `decision`.

### Open verification items

Steps tagged 🔎 OV-n resolve [plan open verification item](k3s-bal-1.md#open-verification-items) n. Resolve it at that step and write the answer into the plan, next to the item.

### Sub-agents

If your own instructions say to delegate, you may hand work to sub-agents. Only you update this runbook. It stays the single source of progress.

### Legend

- `[owner]` comes after each step title.
- **Plan:** links to the detail.
- **Do:** lists the concrete actions.
- **Done when:** is the completion criterion.
- ⚠️ marks an irreversible step.
- ⏳ marks a deferred step, which may run after later steps and blocks only the gate it names.

---

## Phase 0: Preparation

Plan: [Phase 0](k3s-bal-1.md#phase-0). Repo, TrueNAS, Infisical and UDM only. No cluster impact.

- [ ] **P0.1 Review the inferred plan parts** `[together]`
  - Plan: [Decisions](k3s-bal-1.md#decisions), every phase's Gate/Rollback, [Phase 2c](k3s-bal-1.md#phase-2c), [Phase 5](k3s-bal-1.md#phase-5), [Open verification items](k3s-bal-1.md#open-verification-items)
  - Do: an earlier agent inferred these parts, and the user has not confirmed them. Walk the user through each one at a time:
    1. Decisions table, "Why" column, row by row.
    2. Gate and Rollback of every phase (0, 1, 2a, 2b, 2c, 3, 4, 5).
    3. Phase 2c rollback: the spark RKE2 install is gone after the wipe, and AI stays degraded.
    4. Phase 5 stance: no rollback for the old clusters, recovery only from Velero/CNPG/etcd snapshots.
    5. OV-4 (ZFS snapshot of the TrueNAS S3 dataset as a pre-cutover step) and OV-5 (other `ZENDO_` keys).
  - Done when: each item is accepted or corrected, corrections are edited into the plan, and the log line lists each outcome.

- [x] **P0.2 Create the branches** `[agent]`
  - Do: `git switch migration/k3s-bal-1 || git switch -c migration/k3s-bal-1` in `/Users/niklas/git/homelab` and in `/Users/niklas/git/app-settings`. The untracked `docs/` comes along.
  - Done when: `git branch --show-current` prints `migration/k3s-bal-1` in both repos.

- [ ] **P0.3 DECIDE: how changes reach the clusters** `[together]`
  - Context: no Argo Application sets `targetRevision` on the repo sources (for example `apps/argocd-apps/helm/templates/apps/velero.yaml`), so every cluster follows the default branch. zendo changes (Velero namespaces in P1.15, curaops in P2a.1, sync-off in stage 1) also have to reach main.
  - Options: (a) a PR and merge to main per change set; (b) k3s-bal-1 Argo tracks `migration/k3s-bal-1` during the migration, while zendo changes go through main; (c) something else.
  - Done when: the choice is recorded in the plan [Decisions](k3s-bal-1.md#decisions) table and logged.

- [ ] **P0.4 DECIDE: unlisted zendo workload apps** `[together]`
  - Plan: [App groups](k3s-bal-1.md#app-groups), [Not carried over](k3s-bal-1.md#not-carried-over)
  - Context: `app-settings/workload-apps/settings/zendo/` enables apps that appear in no group and are not on the "Not carried over" list:
    - `immo-crawler`
    - `gateways` (holds the internal/external gateways that k3s-bal-1 needs too)
    - `otel-ebpf` (the plan lists it as a platform app, but it lives in app-settings)
  - Decide for each one: which group or phase, which repo, carry over or drop.
  - Done when: the plan's App groups or Not carried over list is updated and the decision is logged.

- [ ] **P0.5 DECIDE: how to turn off auto-sync for one app on zendo** `[together]`
  - Plan: [Per-app cutover procedure](k3s-bal-1.md#per-app-cutover-procedure), stage 1
  - Context: `app-settings/workload-apps/helm/templates/apps/*.yaml` hard-codes `automated: {selfHeal: true, prune: true}`. The parent `workload-apps` app also self-heals, so a manual `argocd app set --sync-policy none` gets reverted.
  - Options: (a) add a per-app values toggle (for example `apps.<app>.autoSync: false`) to the templates and set it in the zendo values; (b) suspend auto-sync on the parent `workload-apps`, then patch the child; (c) something else.
  - Done when: the method is recorded in the plan procedure notes and logged. If (a), implementing the toggle becomes part of P0.28.

- [ ] **P0.6 DECIDE: node identity and Ansible access** `[together]`
  - Plan: [Node roles](k3s-bal-1.md#node-roles), [Ansible](k3s-bal-1.md#ansible)
  - Decide:
    - the hostname of every node: cp1-3, w1-4, the omni-local box, the DGX (current names are `t3s-zendo-*`, `omni-local-cp1`, `spark`)
    - the SSH user, key and sudo for Ansible
    - the DGX first-boot user
  - Done when: recorded in the plan Node roles section and logged.

- [ ] **P0.7 DECIDE: Ubuntu install method and disk split** `[together]`
  - Plan: [Storage](k3s-bal-1.md#storage), [OS and distro](k3s-bal-1.md#os-and-distro)
  - Decide:
    - manual installer or autoinstall (cloud-init) USB
    - who creates the root LV (~60 GB) and the `/var/lib/rancher` LV (~40 GB), the installer or the `lvm-topolvm` role
    - the VG name
    - the thin pool name and size per node class (~140 / ~350 / ~800 GB)
  - Done when: recorded in the plan Storage section and logged.

- [ ] **P0.8 DECIDE: k3s version pin** `[together]`
  - Plan: [OS and distro](k3s-bal-1.md#os-and-distro)
  - Do: propose an exact k3s release. Check it against the Cilium chart version in the repo values (`apps/argocd-apps/settings/zendo/`, cilium `targetRevision`), the DRA API version that `intel-gpu-resource-driver` needs, and GPU Operator support.
  - Done when: the version is recorded in the plan and logged.

- [ ] **P0.9 DECIDE: secret delivery to Ansible** `[together]`
  - Plan: [etcd snapshots](k3s-bal-1.md#etcd-snapshots)
  - Decide where Ansible reads these from at runtime (for example an `infisical run` wrapper, like `just generate` uses today):
    - the k3s token
    - the etcd-s3 access keys
    - the private CA for `etcd-s3-endpoint-ca`
  - Done when: recorded in the plan Ansible section and logged.

- [ ] **P0.10 DECIDE: the API name record** `[together]`
  - Plan: [API endpoint and networking](k3s-bal-1.md#api-endpoint-and-networking)
  - Decide where `k3s-bal-1.bal.949x.net` → 10.96.10.170 lives (UDM local DNS or Cloudflare) and who creates it.
  - Done when: recorded in the plan and logged.

- [ ] **P0.11 DECIDE: what the P0 gate's "Ansible dry-run" means** `[together]`
  - Plan: [Phase 0 gate](k3s-bal-1.md#phase-0)
  - Context: no Ubuntu host exists before P1.5, so `--check` has no target.
  - Options: `ansible-lint` plus `--syntax-check` only; a throwaway Ubuntu 24.04 VM; or `--check --diff` as the first action in P1.6.
  - Done when: recorded in the plan Phase 0 gate and logged.

- [ ] **P0.12 Ansible scaffold** `[agent]`
  - Plan: [Ansible](k3s-bal-1.md#ansible), [Clusters](k3s-bal-1.md#clusters)
  - Do: create `clusters/k3s-bal-1/ansible/` with:
    - `ansible.cfg`
    - `inventory.yaml`, with groups `servers` (cp1-3), `agents` (w1-4, omni-local box), `dgx`, IPs unchanged from the plan, and hostnames from P0.6
    - `group_vars/`
    - `clusters/k3s-bal-1/README.md`
  - Done when: `ansible-inventory -i clusters/k3s-bal-1/ansible/inventory.yaml --graph` shows every node in the right group.

- [ ] **P0.13 Roles: `os-baseline`, `lvm-topolvm`, `smartmontools`** `[agent]`
  - Plan: [OS and distro](k3s-bal-1.md#os-and-distro), [Storage](k3s-bal-1.md#storage), [Observability](k3s-bal-1.md#observability)
  - Do:
    - `os-baseline`: HWE kernel `linux-generic-hwe-24.04`, unattended-upgrades security-only.
    - `lvm-topolvm`: the layout from P0.7.
    - `smartmontools`: install and enable.
  - Done when: the roles pass the P0.11 check, and the diff is shown to the user.

- [ ] **P0.14 Role: `k3s`** `[agent]` 🔎 OV-1, OV-2
  - Plan: [k3s server config](k3s-bal-1.md#k3s-server-config), [etcd snapshots](k3s-bal-1.md#etcd-snapshots), [Node roles](k3s-bal-1.md#node-roles)
  - Do:
    - Write `config.yaml` templates with every server key from the plan table, plus:
      - the pinned version from P0.8
      - `cluster-init` on the first server only
      - `cluster-cidr: 10.21.0.0/16`, `service-cidr: 10.22.0.0/16`
      - `etcd-s3` settings, hourly while there are 2 servers (a variable, so P5.5 can switch it to 6 h)
    - Servers: `system-reserved`/`kube-reserved` ~1 CPU / 2 GB.
    - Agent labels and taints from Node roles:
      - `homelab/disk-health=degraded` on w1/w2
      - the w4 pin label
      - `dedicated=gpu:NoSchedule` on the DGX
    - containerd template `config-v3.toml.tmpl` using `{{ template "base" . }}` (OV-1).
    - CDI enabled (OV-2).
    - Write the OV-1 and OV-2 answers into the plan.
  - Done when: the role passes the P0.11 check, and OV-1 and OV-2 are answered in the plan.

- [ ] **P0.15 Roles: `kube-vip`, `cilium-bootstrap`** `[agent]`
  - Plan: [API endpoint and networking](k3s-bal-1.md#api-endpoint-and-networking)
  - Do:
    - `kube-vip`: ARP, control-plane only, VIP 10.96.10.170, manifest into `/var/lib/rancher/k3s/server/manifests/`, `tls-san` includes the VIP name.
    - `cilium-bootstrap`: one-time `helm install` with the chart version and values from the repo (`apps/cilium/settings/global-*` plus `apps/cilium/settings/k3s-bal-1/*`, see P0.23), so Argo CD adopts it without a diff.
  - Done when: both roles pass the P0.11 check, and the values they read are the repo files.

- [ ] **P0.16 Role and playbooks: `dgx`** `[agent]`
  - Plan: [DGX handling](k3s-bal-1.md#dgx-handling)
  - Do:
    - Baseline, nvidia-container-toolkit check, k3s agent, and the `dedicated=gpu:NoSchedule` taint.
    - Keep the k3s `runtimes` component.
    - `dgx-out` playbook: label `homelab/state=out`, cordon, drain, `systemctl disable --now k3s-agent`.
    - `dgx-in` playbook: the reverse.
    - Never delete the Node object, and keep `/etc/rancher/node/`.
  - Done when: the playbooks pass the P0.11 check, and the user has reviewed both playbooks.

- [ ] **P0.17 justfile recipes and etcd restore doc** `[agent]`
  - Plan: [Ansible](k3s-bal-1.md#ansible), [etcd snapshots](k3s-bal-1.md#etcd-snapshots)
  - Do:
    - Add `just` recipes, one per playbook (baseline, k3s server/agent, kube-vip, cilium bootstrap, dgx-in, dgx-out), in the existing justfile style.
    - In `clusters/k3s-bal-1/README.md`, document the restore procedure `k3s server --cluster-reset --cluster-reset-restore-path=...`, including fetching the snapshot from S3.
  - Done when: `just --list` shows the recipes, and the README has the restore procedure.

- [ ] **P0.18 DECIDE: kured and system-upgrade-controller while etcd has 2 members** `[together]`
  - Plan: [Risks](k3s-bal-1.md#risks) ("avoid unnecessary reboots of cp2/cp3"), [OS and distro](k3s-bal-1.md#os-and-distro)
  - Decide the reboot window, and whether kured and SUC skip servers or pause until P5.5.
  - Done when: recorded in the plan and logged.

- [ ] **P0.19 DECIDE: new platform app charts and storage names** `[together]`
  - Plan: [Platform apps](k3s-bal-1.md#platform-apps-on-k3s-bal-1), [Storage](k3s-bal-1.md#storage)
  - Context: there is no `apps/<app>` dir or Argo template yet for these apps:
    - topolvm
    - kured
    - system-upgrade-controller
    - smartctl exporter
    - the CNPG barman-cloud plugin
    - otel-ebpf (if P0.4 put it in this repo)
  - Decide for each: chart source and version.
  - Also decide:
    - the TopoLVM StorageClass name
    - NFS for media: `csi-driver-nfs` (exists in the repo, commented out for zendo) or direct NFS volumes
  - Done when: recorded in the plan and logged.

- [ ] **P0.20 DECIDE: backup parameters** `[together]`
  - Plan: [Backups](k3s-bal-1.md#backups)
  - Decide:
    - the k3s-bal-1 Velero schedule(s) and TTL
    - the offsite Cloud Sync provider (B2, Hetzner, ...) and its schedule
  - Done when: recorded in the plan Backups section and logged.

- [ ] **P0.21 DECIDE: who creates the per-app DNS records** `[together]`
  - Plan: [Per-app cutover procedure](k3s-bal-1.md#per-app-cutover-procedure) stage 6, [Platform apps](k3s-bal-1.md#platform-apps-on-k3s-bal-1) (external-dns)
  - Context: external-dns on k3s-bal-1 would publish an A record as soon as an HTTPRoute exists, which is before stage 5 is verified.
  - Decide: a manual Cloudflare record (the user does it), or external-dns, gated by an annotation or by adding the route only after verification. Check how zendo's external-dns owns the existing records.
  - Done when: recorded in the plan procedure and logged.

- [ ] **P0.22 Argo CD app-of-apps for k3s-bal-1** `[agent]`
  - Plan: [Platform apps](k3s-bal-1.md#platform-apps-on-k3s-bal-1), [Not carried over](k3s-bal-1.md#not-carried-over)
  - Do:
    - Create `apps/argocd-apps/settings/k3s-bal-1/k3s-bal-1-argocd-apps-helm-values.yaml` with `instance: k3s-bal-1`, every platform app (an app is enabled when its key is present), `projects.workloads.enabled: true`, and none of the Not-carried-over apps.
    - Add templates for the new apps in `apps/argocd-apps/helm/templates/apps/`.
    - Extend the namespace list in `apps/argocd-apps/helm/templates/projects/infra-appproject.yaml`.
  - Done when: `helm template apps/argocd-apps/helm -f <k3s-bal-1 values>` renders one Application per platform app and none for the dropped ones.

- [ ] **P0.23 Values: networking** `[agent]`
  - Plan: [API endpoint and networking](k3s-bal-1.md#api-endpoint-and-networking)
  - Do: create `apps/<app>/settings/k3s-bal-1/k3s-bal-1-<app>[-config]-helm-values.yaml` for:
    - `cilium` (+config):
      - kube-proxy replacement, WireGuard, Hubble, Gateway API
      - `k8sServiceHost: k3s-bal-1.bal.949x.net`, `k8sServicePort: 6443`
      - pod CIDR 10.21.0.0/16
      - BGP local ASN 65021, peer 10.96.10.1 ASN 65000; node selector label (zendo uses `bgp=65020`)
      - LB pools: internal 10.96.212.100-150, external 10.96.212.200-250
    - `gateway-api-crds`
    - `cert-manager` (Cloudflare DNS-01)
    - `external-dns` (own `txt-owner-id`; proxied per HTTPRoute annotation; per P0.21)
  - Done when: `helm template` renders for each app, and the user has reviewed the diff.

- [ ] **P0.24 Values: secrets and GitOps** `[agent]`
  - Plan: [Platform apps](k3s-bal-1.md#platform-apps-on-k3s-bal-1), [Backup, network, GitOps](k3s-bal-1.md#backup-network-gitops)
  - Do: k3s-bal-1 values for:
    - `external-secrets` (`infisical-secret-store`, new Universal Auth identity, reading the bootstrap secret created in P1.11)
    - `argocd` (single instance)
  - Done when: `helm template` renders, and no secret value appears in git.

- [ ] **P0.25 Values: storage and backup** `[agent]`
  - Plan: [Storage](k3s-bal-1.md#storage), [Backups](k3s-bal-1.md#backups), [Data movement rules](k3s-bal-1.md#data-movement-rules)
  - Do: k3s-bal-1 values for:
    - `topolvm` (default StorageClass, thin pools)
    - `snapshot-controller`
    - NFS (per P0.19)
    - `cloudnative-pg` plus the barman-cloud plugin
    - `velero` (+config):
      - BSL `k3s-bal-1-*` bucket
      - zendo's `zendo-velero-backup` bucket as a second BSL with `accessMode: ReadOnly`
      - storage class mapping `ceph-block` → TopoLVM class (`change-storage-class-config` ConfigMap)
      - schedules from P0.20, covering every stateful namespace
  - Done when: `helm template` renders, and the read-only BSL and storage class mapping are present.

- [ ] **P0.26 Values: observability** `[agent]`
  - Plan: [Observability](k3s-bal-1.md#observability), [Node roles](k3s-bal-1.md#node-roles)
  - Do: k3s-bal-1 values for:
    - `kube-prometheus-stack`, `thanos`, `loki`, `tempo` (fresh `k3s-bal-1-*` buckets)
    - `grafana`
    - `alloy`
    - smartctl exporter
    - otel-ebpf (per P0.4)
  - Alerts to include:
    - etcd `etcd_disk_wal_fsync_duration_seconds` and `etcd_disk_backend_commit_duration_seconds`
    - wear >80%
    - pending/reallocated sectors
    - rising CRC errors and link resets
    - kernel `I/O error` (Loki)
    - thin pool >80%
    - NotReady ignored for `homelab/state=out`
  - Done when: `helm template` renders, and every alert listed above exists as a rule.

- [ ] **P0.27 Values: nodes and GPU** `[agent]` 🔎 OV-3
  - Plan: [DGX handling](k3s-bal-1.md#dgx-handling), [OS and distro](k3s-bal-1.md#os-and-distro), [Node roles](k3s-bal-1.md#node-roles)
  - Do: k3s-bal-1 values for:
    - `node-feature-discovery`, `intel-gpu-resource-driver`, `intel-xpumd`, `tailscale-operator`
      - `tailscale-operator-config` must list `10.97.0.0/16` in `subnetRouter.advertiseRoutes` next to the Balzers routes (see [Tailscale fallback route](k3s-bal-1.md#tailscale-fallback-route-for-steg-1097016)). Do not apply it before P1.13a.
    - `gpu-operator`: move the useful parts of `apps/gpu-operator/settings/spark/`; set `driver.enabled=false`, `toolkit.enabled=false`; tolerate the DGX taint
    - `vllm`: move from `apps/vllm/settings/spark/`; expose an in-cluster Service; tolerate the DGX taint
    - `system-upgrade-controller`: plans for servers, then agents, plus a separate DGX plan
    - `kured` (per P0.18)
  - Write the OV-3 answer (values part) into the plan.
  - Done when: `helm template` renders, and OV-3 is answered on paper. The live check comes in P2c.5.

- [ ] **P0.28 app-settings instance `k3s-bal-1`** `[agent]`
  - Plan: [app-settings repo changes](k3s-bal-1.md#app-settings-repo-changes-instance-k3s-bal-1), [Data movement rules](k3s-bal-1.md#data-movement-rules)
  - Do, in `/Users/niklas/git/app-settings`:
    - Create `workload-apps/settings/k3s-bal-1/k3s-bal-1-workload-apps-helm-values.yaml` with no apps enabled yet. Stage 4 of each cutover adds the app.
    - Create per-app `*/settings/k3s-bal-1/` and `*/manifests/k3s-bal-1/`.
    - Default class instead of `ceph-block` (Plex, Valheim).
    - A w4 label pin instead of `t3s-zendo-w4`.
    - Drop the Plex `PLEX_UID/GID=0` workaround and use the `render` group.
    - LiteLLM backends → the in-cluster vLLM Service.
    - CNPG `recovery` from the zendo barman bucket (serverName = cluster name), with new backups to `k3s-bal-1-<app>-cnpg-cluster-backup` via barman-cloud.
    - Update the `workloads` AppProject namespaces.
    - Add the sync toggle, if P0.5 chose it.
  - Done when: `helm template workload-apps/helm -f <k3s-bal-1 values>` renders, and every bullet in the plan section has a matching change.

- [ ] **P0.29 Infisical machine identity** `[user]`
  - Plan: [Platform apps](k3s-bal-1.md#platform-apps-on-k3s-bal-1) (external-secrets)
  - Do (user, Infisical UI): create a Universal Auth machine identity for k3s-bal-1 with access to project homelab, env prod. Keep the client ID and secret outside the repo. The user enters them in P1.11.
  - Done when: the user confirms the identity exists and the credentials are stored.

- [ ] **P0.30 Infisical neutral keys** `[together]` 🔎 OV-5
  - Plan: [app-settings repo changes](k3s-bal-1.md#app-settings-repo-changes-instance-k3s-bal-1)
  - Do:
    1. Agent: `grep -rn ZENDO_` in app-settings and this repo, and list every key. A grep on 2026-11-25 found many beyond the three known ones: bazarr, prowlarr, sabnzbd, plausible.
    2. User: confirm the list against Infisical, and copy each key to a neutral name (agent proposes the names).
    3. Agent: point the k3s-bal-1 settings at the neutral names.
    4. Write the OV-5 answer into the plan.
  - Done when: every `ZENDO_` key has a neutral copy, the k3s-bal-1 settings reference only neutral names, and OV-5 is answered.

- [ ] **P0.31 TrueNAS buckets** `[user]`
  - Plan: [Phase 0](k3s-bal-1.md#phase-0), [etcd snapshots](k3s-bal-1.md#etcd-snapshots), [Backups](k3s-bal-1.md#backups)
  - Do:
    1. Agent: list the exact names. Take zendo's bucket names with the `zendo-` prefix swapped (for example `zendo-velero-backup` → `k3s-bal-1-velero-backup`) for velero, loki, thanos, tempo; then `k3s-bal-1-etcd-snapshots` and `k3s-bal-1-{litellm,open-webui,umami}-cnpg-cluster-backup`.
    2. User: create them in MinIO on TrueNAS.
  - Done when: the user confirms, and the agent sees every bucket with `mc ls` (or the user's listing).

- [ ] **P0.32 TrueNAS offsite Cloud Sync** `[user]`
  - Plan: [Backups](k3s-bal-1.md#backups)
  - Do: configure Cloud Sync of the backup buckets to the provider from P0.20, and run it once.
  - Done when: the first sync job succeeds, and the objects are visible at the provider.

- [ ] **P0.33 TrueNAS ZFS snapshot test** `[user]` 🔎 OV-4
  - Plan: [Backups](k3s-bal-1.md#backups), [Risks](k3s-bal-1.md#risks)
  - Do: take a manual ZFS snapshot of the S3 dataset on `nas-b01-pool1`. Note the exact UI path or command so every later "ZFS snapshot" stage repeats it. Write the OV-4 answer into the plan.
  - Done when: the snapshot appears in the snapshot list, and the procedure is written in the plan.

- [ ] **P0.34 API name record** `[user]`
  - Plan: [API endpoint and networking](k3s-bal-1.md#api-endpoint-and-networking)
  - Do: create `k3s-bal-1.bal.949x.net` → 10.96.10.170 where P0.10 decided.
  - Done when: `dig +short k3s-bal-1.bal.949x.net` returns 10.96.10.170.

- [ ] **P0.35 UDM BGP peer block for ASN 65021** `[user]`
  - Plan: [API endpoint and networking](k3s-bal-1.md#api-endpoint-and-networking), [Backup, network, GitOps](k3s-bal-1.md#backup-network-gitops)
  - Do:
    1. Agent: add the ASN 65021 neighbor block to `misc/network/unifi-config/bgp.conf` (peers .151-.153, .156-.160, .101).
    2. User: apply it on the UDM-SE.
  - Done when: the UDM shows the new peers configured. They stay Idle until P1.13. The existing 65020 sessions are still Established.

- [ ] **P0.36 Review of Ansible and values** `[together]`
  - Do: run the P0.11 check across all roles and show the output. Walk the user through the diffs from P0.12 to P0.28. Commit and push per P0.3 once the user approves.
  - Done when: the user approves the dry-run output and every values diff.

- [ ] **P0.37 GATE Phase 0** `[together]`
  - Gate (plan):
    - [ ] Ansible dry-run and repo values reviewed (P0.36)
    - [ ] buckets exist (P0.31)
    - [ ] offsite sync verified (P0.32)
    - [ ] ZFS snapshot verified (P0.33)
  - Rollback: [Phase 0](k3s-bal-1.md#phase-0). Nothing to roll back.
  - Done when: every gate box is ticked and the user says go for Phase 1.

---

## Phase 1: Free cp2/cp3, bootstrap k3s-bal-1

Plan: [Phase 1](k3s-bal-1.md#phase-1). From P1.9 until P5.5, etcd has 2 members and zero fault tolerance, so snapshots run hourly.

- [ ] **P1.1 zendo pre-check** `[agent]`
  - Plan: [Clusters](k3s-bal-1.md#clusters), [Risks](k3s-bal-1.md#risks)
  - Do (read-only on zendo):
    - Run `ceph status`.
    - Find which nodes host Ceph mons, mgrs and OSDs, and confirm none of them depend on cp2/cp3.
    - List the PDBs.
    - List the workloads pinned to cp2/cp3.
  - Done when: the log records the placement, Ceph is HEALTH_OK (or the user accepts the current warnings), and nothing blocks removing cp2/cp3.

- [ ] **P1.2 Omni etcd snapshot** `[user]`
  - Do: the user runs the agent's `omnictl` command for a zendo etcd backup, with the `!` prefix.
  - Done when: the snapshot is listed in Omni, and its name is logged.

- [ ] **P1.3 ⚠️ Scale the zendo control plane 3 → 1** `[user]`
  - Do: the user removes cp2 and cp3 from the zendo control plane in Omni. cp1 stays.
  - Done when: Omni shows 1 control plane, and cp2/cp3 are released.

- [ ] **P1.4 Checkpoint: zendo healthy on 1 control plane** `[agent]`
  - Do: check that nodes are Ready, Ceph health, Argo apps Healthy, and the key apps respond.
  - Done when: zendo is healthy. This is the last point for the Phase 1 rollback (re-add the machines in Omni before wiping them).

- [ ] **P1.5 ⚠️ Install Ubuntu on cp2 and cp3** `[user]`
  - Plan: [OS and distro](k3s-bal-1.md#os-and-distro), P0.6, P0.7
  - Do: the agent gives exact BIOS, USB and installer instructions (hostname, IP, disk layout). The user installs.
  - Done when: `ssh <user>@10.96.10.152` and `.153` work, and `lsb_release -d` shows Ubuntu 24.04.

- [ ] **P1.6 Ansible baseline on cp2 and cp3** `[agent]`
  - Do: run the `just` recipes for `os-baseline`, `lvm-topolvm` and `smartmontools` (with `--check --diff` first if P0.11 chose that).
  - Done when: `uname -r` shows the HWE kernel, `lvs` shows the thin pool at about 140 GB, and `smartctl -a` runs.

- [ ] **P1.7 k3s cluster-init on cp2, with kube-vip** `[agent]`
  - Plan: [API endpoint and networking](k3s-bal-1.md#api-endpoint-and-networking) bootstrap order
  - Done when: `kubectl --server https://k3s-bal-1.bal.949x.net:6443 get nodes` answers through the VIP, and the node is NotReady (no CNI yet).

- [ ] **P1.8 Cilium bootstrap** `[agent]`
  - Done when: the cp2 node is Ready, and `cilium status` is OK with kube-proxy replacement and WireGuard on.

- [ ] **P1.9 cp3 joins as the second server** `[agent]`
  - Done when:
    - both nodes are Ready
    - etcd has 2 members
    - `k3s etcd-snapshot save` uploads to `k3s-bal-1-etcd-snapshots/k3s-bal-1`
    - the hourly schedule is active

- [ ] **P1.10 DECIDE: etcd restore test** `[together]`
  - Plan: [Risks](k3s-bal-1.md#risks) ("tested restore procedure"), [etcd snapshots](k3s-bal-1.md#etcd-snapshots)
  - Decide whether, when and where to test the restore from P0.17: now, on the still-empty cluster, or on a scratch VM.
  - Done when: the decision is recorded in the plan and logged. If the test is now, run it and log the result.

- [ ] **P1.11 Bootstrap secret for external-secrets** `[user]`
  - Do: the agent gives the `kubectl create secret ...` command with placeholders. The user runs it with `!` and fills in the P0.29 credentials, so the values stay out of the transcript.
  - Done when: the agent sees the Secret exists (names only, not data).

- [ ] **P1.12 Bootstrap Argo CD** `[agent]`
  - Plan: [Platform apps](k3s-bal-1.md#platform-apps-on-k3s-bal-1). Order as in `clusters/zendo/README.md`: gateway-api CRDs, Cilium (+config), ESO, Argo CD, then the `argocd-apps` chart.
  - Do: `helm install` Argo CD with the k3s-bal-1 values, then install `apps/argocd-apps/helm` with the k3s-bal-1 values.
  - Done when: Argo CD shows every platform Application, and the cilium Application is Synced with no restart of the Cilium pods.

- [ ] **P1.13 G1 platform healthy** `[agent]`
  - Done when:
    - every platform Application is Synced and Healthy
    - a cert-manager test certificate is issued
    - an ExternalSecret has synced
    - a TopoLVM test PVC and VolumeSnapshot work
    - an LB IP is assigned from 10.96.212.100-150
    - the user confirms the BGP sessions for ASN 65021 are Established on the UDM
    - Velero's own BSL is Available
    - Grafana shows the new nodes

- [ ] **P1.13a Tailscale fallback route for Steg** `[together]`
  - Plan: [Tailscale fallback route](k3s-bal-1.md#tailscale-fallback-route-for-steg-1097016)
  - Precondition: the `k3s-ste-1-local-networks-subnet-router` Connector on k3s-ste-1 is online and advertising `10.97.0.0/16`, so it joined the tailnet first and stays primary. If k3s-bal-1 came up first, Balzers is primary: re-create the Balzers Connector after Steg's is online (reachable but hairpinned until then).
  - Do:
    - `[agent]` add `10.97.0.0/16` to the k3s-bal-1 Connector's `subnetRouter.advertiseRoutes` (Balzers routes stay). Never add it to the zendo/omni-local connectors.
    - `[user]` approve the route in the Tailscale admin console, unless `autoApprovers` covers it.
    - `[together]` failover test:
      - Admin console: confirm the Steg connector is primary for `10.97.0.0/16` and the Balzers connector is listed as a fallback.
      - From an off-LAN laptop on Tailscale only: `curl https://s3.ste.949x.net:9000/minio/health/live` succeeds.
      - Scale the Steg connector down: `kubectl --context k3s-ste-1 -n tailscale-operator scale statefulset <connector-statefulset> --replicas=0` (find the name with `kubectl --context k3s-ste-1 -n tailscale-operator get sts`).
      - Within about 15-60 s the admin console shows Balzers as primary, and the NAS `10.97.10.2` or a UniFi IP and the curl above still answer.
      - Scale the Steg connector back to 1. Expect that primary does not move back automatically while the Balzers connector exists (default active-passive keeps the earlier-joined primary only as long as it is online; whether it returns after re-registration is unverified). If Balzers stays primary, re-create the Balzers Connector.
  - Done when: the route is approved, the failover test passed and the result is logged, and Steg is primary again.

- [ ] **P1.14 zendo Velero BSL, read-only, on k3s-bal-1** `[agent]`
  - Plan: [Data movement rules](k3s-bal-1.md#data-movement-rules)
  - Done when: `velero backup-location get` shows the zendo BSL as Available and ReadOnly, and `velero backup get` lists zendo backups.

- [ ] **P1.15 Add the missing namespaces to zendo Velero** `[agent]`
  - Do: add bazarr, prowlarr, sabnzbd and configarr to the zendo Velero config values (`apps/velero/settings/zendo/`) and roll it out per P0.3. Take no backup now: backups happen at cutover.
  - Done when: the zendo Velero Schedule spec includes the four namespaces.

- [ ] **P1.16 GATE Phase 1** `[together]`
  - Gate (plan):
    - [ ] both nodes Ready
    - [ ] VIP reachable
    - [ ] etcd snapshot to MinIO succeeds
    - [ ] G1 healthy
    - [ ] zendo still healthy on 1 control plane
  - Rollback: [Phase 1](k3s-bal-1.md#phase-1). Re-add the machines to the zendo control plane in Omni, which is only possible before P1.5 wipes them.
  - Done when: every gate box is ticked and the user says go.

---

## Phase 2a: Undeploy curaops from zendo

Plan: [Phase 2a](k3s-bal-1.md#phase-2a), [Not carried over](k3s-bal-1.md#not-carried-over).

- [ ] **P2a.1 ⚠️ Undeploy curaops** `[agent]`
  - Do:
    - Remove `curaops-backend`, `curaops-backend-redis` and `curaops-backend-cnpg-cluster` from `app-settings/workload-apps/settings/zendo/zendo-workload-apps-helm-values.yaml`, and roll out per P0.3. This deletes the PVCs.
    - Keep the buckets `zendo-curaops-backend-cnpg-cluster-backup` and `zendo-curaops-backend-data` untouched.
  - Done when: the curaops Applications and namespace are gone on zendo.

- [ ] **P2a.2 GATE Phase 2a** `[agent]`
  - Gate (plan):
    - [ ] Ceph healthy
    - [ ] curaops buckets intact (objects listed in both)
  - Rollback: [Phase 2a](k3s-bal-1.md#phase-2a). Redeploy from git on zendo.
  - Done when: both boxes are ticked.

---

## Phase 2b: G4 media automation

Plan: [Phase 2b](k3s-bal-1.md#phase-2b), [Per-app cutover procedure](k3s-bal-1.md#per-app-cutover-procedure). Track every stage in the [G4 table](#g4-media-automation). This first real-data restore is the rehearsal for the pattern later groups follow.

- [ ] **P2b.1 DECIDE: G4 batching, order and restore pattern** `[together]`
  - Context: the G4 apps call each other in-cluster (configarr and bazarr call `sonarr.sonarr.svc.cluster.local` and `radarr.radarr.svc...`). Under the rule "no cross-cluster in-cluster calls", the group moves stage by stage as one batch.
  - Do:
    - Check the cross-group links stored in the apps' own databases: Tautulli → Plex (G5), Seerr (G5) → Sonarr/Radarr. If either uses `svc.cluster.local` URLs, it breaks across clusters.
    - Check the free RAM on cp2/cp3 (plan: about 15 of 24 GB).
  - Decide:
    - the batch and order
    - the stage-4 pattern: Velero restore first and then enable the Argo app, or the reverse
  - Done when: recorded in the plan (Phase 2b and the procedure notes) and logged.

- [ ] **P2b.2 Stages 1-2 on zendo** `[agent]`
  - Do: for every G4 row, apply stage 1 (PVs to `Retain`, auto-sync off per P0.5), then stage 2 (scale to 0). Confirm before scaling.
  - Done when: columns 1-2 are ticked, and `kubectl get pv` shows `Retain` with 0 replicas for every G4 app.

- [ ] **P2b.3 Stage 3: final backups** `[agent]` + `[user]`
  - Do:
    1. Agent: on zendo, `velero backup create <app>-final-<date> --include-namespaces <app>` per app.
    2. User: ZFS snapshot (procedure from P0.33).
  - Done when: column 3 is ticked, each backup is `Completed` with no errors, and the snapshot name is logged.

- [ ] **P2b.4 Stage 4: restore on k3s-bal-1** `[agent]`
  - Do: restore from the zendo BSL with the storage class mapping, and enable the apps in the k3s-bal-1 workload-apps values, in the P2b.1 order.
  - Done when: column 4 is ticked, every pod is Running, and the PVCs are Bound on the TopoLVM class.

- [ ] **P2b.5 Stage 5: verify** `[agent]` + `[user]`
  - Do:
    - Agent: check the NFS mounts and paths, check that data and history are present, and confirm only one instance per *arr (zendo at 0).
    - Agent: `curl --resolve <host>:443:10.96.212.100 https://<host>` per app.
    - User: a UI spot-check.
  - Done when: column 5 is ticked, and the "Verified on" date is filled in per app.

- [ ] **P2b.6 Stage 6: DNS** `[user]` (per P0.21)
  - Do: create a per-app A record, unproxied, → 10.96.212.100. Confirm first.
  - Done when: column 6 is ticked, and `dig +short <app>.apps.949x.net` returns 10.96.212.100.

- [ ] **P2b.7 GATE Phase 2b** `[together]`
  - Gate (plan):
    - [ ] apps working on k3s-bal-1
    - [ ] NFS paths correct
    - [ ] only one instance of each *arr running
  - Rollback: [Phase 2b](k3s-bal-1.md#phase-2b). Delete the DNS records and scale zendo back up. This works until stage 7.
  - Done when: every gate box is ticked. Add P2b.8 to **Waiting**, due on the latest "Verified on" + 7 days.

- [ ] **P2b.8 ⏳ ⚠️ Stage 7: remove G4 from zendo** `[agent]`
  - Blocks: the P3.5 gate.
  - Do: once 7 days are OK, remove the apps from the zendo workload-apps values and delete the retained PVs/PVCs. Confirm first.
  - Done when: column 7 is ticked, and no G4 Application or PVC is left on zendo.

---

## Phase 2c: DGX window + G2

Plan: [Phase 2c](k3s-bal-1.md#phase-2c), [DGX handling](k3s-bal-1.md#dgx-handling). Track every stage in the [G2 table](#g2-ai). AI apps are offline from P2c.2 until P2c.9 (hours).

- [ ] **P2c.1 DGX window go/no-go** `[together]`
  - Do: confirm the P2b gate passed. Confirm nothing on spark needs saving (config is in git, the model cache is disposable). Agree on the downtime window.
  - Done when: the user says go.

- [ ] **P2c.2 ⚠️ Wipe the DGX with the recovery USB** `[user]`
  - Do:
    1. Download the DGX Spark recovery software from nvidia.com.
    2. Run `CreateUSBKeyMacOS.sh` on a USB stick of 16 GB or more.
    3. In UEFI, restore defaults, then use boot override and choose START RECOVERY. This erases the SSD and updates firmware.
  - Done when: the user confirms the recovery finished.

- [ ] **P2c.3 First-boot setup at the console** `[user]`
  - Do: set the user and hostname from P0.6, IP 10.96.10.160, and an SSH key.
  - Done when: the agent can `ssh` in, and DGX OS 7.6.0 is confirmed.

- [ ] **P2c.4 Ansible `dgx` role** `[agent]`
  - Done when:
    - the node is Ready
    - it has the `dedicated=gpu:NoSchedule` taint
    - the `nvidia` RuntimeClass exists
    - the toolkit check passes

- [ ] **P2c.5 GPU Operator and vLLM on k3s-bal-1** `[agent]` 🔎 OV-3
  - Do: enable `gpu-operator` and `vllm` in the k3s-bal-1 argocd-apps values. Write the live OV-3 result into the plan.
  - Done when: `nvidia.com/gpu` is allocatable on the DGX, and vLLM `/v1/models` answers through its in-cluster Service once the model has downloaded.

- [ ] **P2c.6 Stages 1-3 on zendo for G2** `[agent]` + `[user]`
  - Do: stage 1 (Retain, sync off) and stage 2 (scale to 0) for litellm, docling and open-webui; then stage 3: a final CNPG backup (litellm, open-webui), Velero, and a ZFS snapshot (user).
  - Done when: columns 1-3 are ticked, the CNPG backups are completed, and the snapshot name is logged.

- [ ] **P2c.7 Stage 4: restore G2 on k3s-bal-1** `[agent]`
  - Plan: [Data movement rules](k3s-bal-1.md#data-movement-rules)
  - Do: CNPG `recovery` from the zendo barman bucket, with new backups to the `k3s-bal-1-*` buckets. Redis starts empty. LiteLLM points at the in-cluster vLLM Service. Use the stage-4 pattern from P2b.1.
  - Done when: column 4 is ticked, the CNPG clusters are healthy, and the first barman-cloud backup to the new bucket succeeds.

- [ ] **P2c.8 Stage 5: verify G2** `[agent]` + `[user]`
  - Do:
    - Agent: a LiteLLM test completion through vLLM.
    - User: open-webui login (OIDC) and a chat that uses docling.
    - Agent: `curl --resolve` checks.
  - Done when: column 5 is ticked and the "Verified on" date is filled in.

- [ ] **P2c.9 Stage 6: DNS for G2** `[user]` (per P0.21)
  - Done when: column 6 is ticked, and `dig` returns 10.96.212.100 for litellm and openwebui (and docling, if it has a route).

- [ ] **P2c.10 GATE Phase 2c** `[together]`
  - Gate (plan):
    - [ ] DGX Ready and tainted
    - [ ] vLLM serving
    - [ ] LiteLLM reaches it through the in-cluster Service
    - [ ] AI apps verified
  - Rollback: [Phase 2c](k3s-bal-1.md#phase-2c). Roll back only the apps on zendo. AI stays degraded until the DGX is back.
  - Done when: every gate box is ticked. Add P2c.11 to **Waiting**.

- [ ] **P2c.11 ⏳ ⚠️ Stage 7: remove G2 from zendo** `[agent]`
  - Blocks: the P3.5 gate.
  - Do: once 7 days are OK, remove the apps and the retained PVs/PVCs from zendo. Confirm first.
  - Done when: column 7 is ticked.

---

## Phase 3: Final-window rehearsal

Plan: [Phase 3](k3s-bal-1.md#phase-3). zendo is untouched in this phase.

- [ ] **P3.1 Pick the rehearsal backups** `[together]`
  - Do: list the latest zendo Velero backups for plex, seerr, umami and the 3 valheim namespaces, and the umami barman backups. Together, decide whether to take fresh ad-hoc backups (no downtime). Check the PVC sizes against free thin pool space on cp2/cp3.
  - Done when: the backup names are logged and the space fits.

- [ ] **P3.2 Restore into scratch namespaces** `[agent]`
  - Do:
    - Velero restore with `--namespace-mappings <ns>:rehearsal-<ns>`, excluding Services and HTTPRoutes (no LB IPs, no routes).
    - umami: a CNPG `recovery` cluster in the scratch namespace with **no backup config**, so it never writes to a bucket path.
  - Done when: the scratch PVCs are Bound, no new LB IP is allocated, and no new route exists.

- [ ] **P3.3 Verify the rehearsal restores** `[agent]`
  - Do:
    - Plex: SQLite `PRAGMA integrity_check` on the Plex DB.
    - Valheim: compare `.db`/`.fwl` file sizes and timestamps per world against the source.
    - umami: the DB is recovered and row counts look plausible.
  - Done when: all three checks pass, and the results are logged.

- [ ] **P3.4 Delete the scratch namespaces** `[agent]`
  - Done when: no `rehearsal-*` namespace or PV is left.

- [ ] **P3.5 GATE Phase 3** `[together]`
  - Gate (plan):
    - [ ] all Phase 2 apps past 7 days and removed from zendo (G4 and G2 column 7 all ✅)
    - [ ] rehearsal restores verified (P3.3)
  - Rollback: [Phase 3](k3s-bal-1.md#phase-3). Delete the scratch namespaces. zendo is untouched.
  - Done when: both boxes are ticked.

---

## Phase 4: Final window

Plan: [Phase 4](k3s-bal-1.md#phase-4). Downtime is about 2-3 h for Plex, Seerr, umami and Valheim. Track every stage in the [G5](#g5-external) and [G6](#g6-valheim) tables.

- [ ] **P4.1 DECIDE: when to delete `*.apps-omni.949x.net`** `[together]`
  - Context: the plan deletes the wildcard in Phase 4, but Omni (`omni.apps-omni.949x.net`) and zendo's API (`kubernetes.omni.apps-omni.949x.net`, see `apps/omni/settings/omni-local/`) are still needed in P5.1-P5.3.
  - Decide whether to keep the P4.17 step or move it after P5.6.
  - Done when: recorded in the plan Phase 4/5 and logged.

- [ ] **P4.2 DECIDE: per-app A records after the wildcard repoint** `[together]`
  - Decide whether the per-app records from stage 6 stay or get deleted once `*.apps.949x.net` points at 10.96.212.100.
  - Done when: recorded in the plan and logged.

- [ ] **P4.3 Window go/no-go** `[together]`
  - Do: confirm the P3.5 gate passed, the user is available for 2-3 h, and players and users are told.
  - Done when: the user says go.

- [ ] **P4.4 Stages 1-2 for G5 and G6** `[agent]`
  - Do: Retain plus sync off, then scale plex, seerr, umami and the 3 Valheim worlds to 0. Confirm first.
  - Done when: columns 1-2 are ticked.

- [ ] **P4.5 Stage 3: final backups** `[agent]` + `[user]`
  - Do:
    1. Agent: Velero backups of the plex, seerr, umami and valheim namespaces, and the umami CNPG backup.
    2. User: ZFS snapshot.
  - Done when: column 3 is ticked, every backup is `Completed`, and the snapshot name is logged.

- [ ] **P4.6 ⚠️ Free .200-.203 on zendo** `[agent]`
  - Do: delete the zendo external-gateway and the Valheim LB Services. Confirm first.
  - Done when: the services are gone, and the user confirms the UDM no longer has routes for 10.96.211.200-203.

- [ ] **P4.7 GATE Phase 4: point of no return** `[together]`
  - Gate (plan):
    - [ ] Phase 3 passed
    - [ ] fresh backups confirmed before Ceph teardown
    - [ ] ZFS snapshot confirmed before Ceph teardown
  - Rollback until here: [Phase 4](k3s-bal-1.md#phase-4). Scale G5 and Valheim back up on zendo, and restore the gateway and services.
  - Done when: every gate box is ticked, and the user gives an explicit go for the Ceph teardown.

- [ ] **P4.8 ⚠️ Tear down Rook-Ceph on zendo** `[agent]`
  - Do: the agent proposes the teardown method (Argo removal and cleanup policy). The user confirms. Then the agent runs it.
  - Done when: no CephCluster or rook-ceph namespace is left on zendo.

- [ ] **P4.9 ⚠️ Remove w3 and w4 from Omni** `[user]`
  - Done when: Omni no longer lists them.

- [ ] **P4.10 ⚠️ Install Ubuntu on w3 and w4** `[user]`
  - Done when: `ssh` works to .158 and .159.

- [ ] **P4.11 w3 and w4 join as agents** `[agent]`
  - Do: Ansible baseline, LVM and k3s agent. Put the w4 pin label on w4.
  - Done when:
    - both nodes are Ready
    - the thin pools are about 350 GB (w3) and about 800 GB (w4)
    - the w4 label is set
    - an Intel DRA ResourceSlice exists for w4

- [ ] **P4.12 Add .200-.203 to the external pool** `[agent]`
  - Do: run this only after P4.6 is confirmed, so the two clusters never advertise the same /32. Add 10.96.211.200-203 to the k3s-bal-1 external pool.
  - Done when: the pool shows the new range, and the user sees a single advertiser per /32 on the UDM.

- [ ] **P4.13 Stage 4: restore G5 and G6** `[agent]`
  - Do: in this order:
    1. umami: CNPG recovery, new bucket.
    2. Seerr.
    3. Plex: on w4, Intel iGPU through DRA.
    4. Valheim worlds: on w4.
    Enable each app in the k3s-bal-1 workload-apps values.
  - Done when: column 4 is ticked, and the pods are Running on the expected nodes.

- [ ] **P4.14 External gateway on .200, Valheim on .201-.203** `[agent]`
  - Do: keep the UDM port forward and `external-gateway.949x.net` unchanged.
  - Done when: the gateway Service has 10.96.211.200, and the Valheim Services have .201-.203.

- [ ] **P4.15 Stage 5: verify externally** `[agent]` + `[user]`
  - Do:
    - User: plex.949x.net, seerr.949x.net and analytics-u1.949x.net from outside, a Plex hardware transcode, and joining each Valheim world by IP.
    - Agent: the umami first backup to the new bucket.
  - Done when: column 5 is ticked and the "Verified on" date is filled in.

- [ ] **P4.16 ⚠️ Repoint the `*.apps.949x.net` wildcard → 10.96.212.100** `[user]`
  - Do: then apply the outcome of P4.2.
  - Done when: `dig +short random-name.apps.949x.net` returns 10.96.212.100.

- [ ] **P4.17 ⚠️ Delete `*.apps-omni.949x.net`** `[user]`
  - Do: delete it at the time P4.1 decided. If P4.1 moved it to Phase 5, mark this step `deferred to P5` and add it to **Waiting**.
  - Done when: `dig` shows no record.

- [ ] **P4.18 GATE Phase 4: close** `[together]`
  - Gate (plan): checked at P4.7. Also confirm: G5 and G6 column 5 all ✅, and both external and internal DNS resolve to k3s-bal-1.
  - Rollback: [Phase 4](k3s-bal-1.md#phase-4). After the point of no return, the only path is a restore from backup on k3s-bal-1.
  - Done when: every box is ticked.

---

## Phase 5: Clean-up

Plan: [Phase 5](k3s-bal-1.md#phase-5).

- [ ] **P5.1 ⚠️ Remove w1 and w2 from Omni, then install Ubuntu** `[user]`
  - Done when: `ssh` works to .156 and .157.

- [ ] **P5.2 w1 and w2 join as agents** `[agent]`
  - Done when: both nodes are Ready, carry `homelab/disk-health=degraded`, and host no single-replica TopoLVM volumes.

- [ ] **P5.3 ⚠️ Delete zendo in Omni** `[user]`
  - Done when: Omni no longer lists zendo. Tick column 7 in the G5 and G6 tables.

- [ ] **P5.4 ⚠️ Install Ubuntu on cp1** `[user]`
  - Done when: `ssh` works to .151.

- [ ] **P5.5 cp1 joins as the third server** `[agent]`
  - Do: Ansible k3s server. Switch the etcd snapshot variable back to every 6 h, retention 28. Lift any P0.18 restrictions.
  - Done when: etcd has 3 healthy members, kube-vip runs on all 3 servers, and the 6 h schedule is active.

- [ ] **P5.6 ⚠️ Decommission Omni** `[agent]`
  - Do: remove `omni` and `omni-bmip` from the omni-local argocd-apps values, and roll out per P0.3. Confirm first.
  - Done when: the Omni workloads are gone from omni-local.

- [ ] **P5.7 ⚠️ Wipe the omni-local box and install Ubuntu** `[user]`
  - Done when: `ssh` works to .101.

- [ ] **P5.8 The omni-local box joins as an agent** `[agent]`
  - Done when: the node is Ready.

- [ ] **P5.9 UDM: remove the old BGP peers** `[user]`
  - Do:
    1. Agent: drop the ASN 65020 block from `misc/network/unifi-config/bgp.conf`.
    2. User: apply it on the UDM.
  - Done when: only the 65021 sessions are left, all Established.

- [ ] **P5.10 ⚠️ Infisical clean-up** `[user]`
  - Do: revoke the zendo and omni-local machine identities, and delete the `ZENDO_` keys listed in P0.30.
  - Done when: the user confirms, and the k3s-bal-1 ExternalSecrets are still all `SecretSynced`.

- [ ] **P5.11 DECIDE: the exact repo removal list** `[together]`
  - Context: the plan says `apps/{omni,rook-ceph,local-path-provisioner,...}`.
  - Decide the full list. Candidates:
    - the Not-carried-over apps (clickhouse-operator, twingate-connector, internal-ingress-nginx)
    - the Talos recipes in the `justfile`
    - curaops in app-settings (to be redeployed fresh later)
    - `apps/*/settings/{zendo,omni-local,spark}`
    - `*/settings/zendo` and `*/manifests/zendo` in app-settings
  - Done when: the list is recorded in the plan Phase 5 and logged.

- [ ] **P5.12 Repo clean-up in both repos** `[agent]`
  - Do: remove everything on the P5.11 list, including `clusters/{zendo,omni-local,spark}`.
  - Done when: `grep -rn "zendo\|omni-local\|spark"` shows only intended leftovers (docs, history), and `helm template` still renders for k3s-bal-1.

- [ ] **P5.13 Old bucket lifecycle** `[user]`
  - Do: check that lifecycle rules exist on the old `zendo-*` and `omni-local-*` buckets, and that the two curaops buckets have **no** expiry.
  - Done when: the user confirms both.

- [ ] **P5.14 Fresh Velero backup of every stateful namespace** `[agent]`
  - Done when: every stateful namespace has a `Completed` backup newer than P5.12.

- [ ] **P5.15 GATE Phase 5** `[together]`
  - Gate (plan):
    - [ ] 3-server etcd healthy
    - [ ] all workloads healthy on k3s-bal-1
    - [ ] a fresh Velero backup of every stateful namespace exists
  - Rollback: [Phase 5](k3s-bal-1.md#phase-5). None for the old clusters. Recovery is a restore from Velero, CNPG or etcd snapshots.
  - Done when: every box is ticked. The migration is done: set the plan's status line to done.

---

## Per-app tracking

The stages are the plan's [per-app cutover procedure](k3s-bal-1.md#per-app-cutover-procedure) steps 1-7. Mark a cell ☐ → ✅, or `n/a` when a stage does not apply (for example no PVC). "Verified on" is the date stage 5 passed. Stage 7 is due at that date + 7 days.

Stages: 1 = Retain and sync off, 2 = scaled to 0, 3 = backup, 4 = restored, 5 = verified, 6 = DNS, 7 = removed from zendo.

### G4 media automation

| App | 1 | 2 | 3 | 4 | 5 | Verified on | 6 | 7 (+7d) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| prowlarr | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| sonarr | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| radarr | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| sabnzbd | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| bazarr | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| configarr | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| tautulli | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |

### G2 AI

| App | 1 | 2 | 3 | 4 | 5 | Verified on | 6 | 7 (+7d) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| litellm | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| docling | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |
| open-webui | ☐ | ☐ | ☐ | ☐ | ☐ | | ☐ | ☐ |

### G5 external

DNS is `n/a`, because the Cloudflare-proxied hosts keep pointing at `external-gateway.949x.net`. Stage 7 happens when zendo is deleted (P5.3).

| App | 1 | 2 | 3 | 4 | 5 | Verified on | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| plex | ☐ | ☐ | ☐ | ☐ | ☐ | | n/a | ☐ P5.3 |
| seerr | ☐ | ☐ | ☐ | ☐ | ☐ | | n/a | ☐ P5.3 |
| umami | ☐ | ☐ | ☐ | ☐ | ☐ | | n/a | ☐ P5.3 |

### G6 Valheim

DNS is `n/a`, because players connect by IP. Stage 7 happens when zendo is deleted (P5.3).

| World | 1 | 2 | 3 | 4 | 5 | Verified on | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| balzers | ☐ | ☐ | ☐ | ☐ | ☐ | | n/a | ☐ P5.3 |
| longis | ☐ | ☐ | ☐ | ☐ | ☐ | | n/a | ☐ P5.3 |
| midgard | ☐ | ☐ | ☐ | ☐ | ☐ | | n/a | ☐ P5.3 |

---

## Session log

Append one line per completed step, partial stop, decision or deviation. Newest at the bottom.

Format: `- YYYY-MM-DD · <step ID> · <done|partial|decision|deviation|follow-up> · <what happened; for partial: exact resume point>`

Example:
`- 2026-11-26 · P0.3 · decision · Option (a): PR and merge to main per change set. Recorded in plan Decisions.`

<!-- log starts below -->
- 2026-11-25 · P0.2 · done · Branch `migration/k3s-bal-1` created, plan and runbook committed. P0.1 (review) still open.
