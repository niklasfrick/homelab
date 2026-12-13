# Migration to k3s-bal-1

**Status: planned, not started (2026-11-25)**

Progress is tracked only in the runbook: [`k3s-bal-1-runbook.md`](k3s-bal-1-runbook.md). This plan is the reference (what and why).

Plan agreed with the owner on 2026-11-25. Planning only: nothing has been executed and no cluster has been touched.

Goal: retire the Talos clusters `omni-local` and `zendo` and the standalone RKE2 cluster `spark`. Replace them with one k3s cluster, `k3s-bal-1`, on Ubuntu 24.04 (DGX OS 7.6.0 on the DGX), migrated one app group at a time.

---

## Contents

1. [Current state](#current-state)
2. [Target state](#target-state)
3. [Decisions](#decisions)
4. [Per-app cutover procedure](#per-app-cutover-procedure)
5. [App groups](#app-groups)
6. [Phases](#phases)
7. [Not carried over](#not-carried-over)
8. [Risks](#risks)
9. [Open verification items](#open-verification-items)

---

## Current state

### Clusters

| Cluster | Distro / mgmt | Nodes | Notes |
| --- | --- | --- | --- |
| `omni-local` | Talos, 1 node | `omni-local-cp1` 10.96.10.101, 8 CPU / 16 GB, 256 GB SATA | Runs **Omni** (manages zendo) plus its own observability |
| `zendo` | Talos, Omni-managed | cp1-cp3 10.96.10.151-153 (4 CPU / 12 GB, 256 GB SATA each) | Rook-Ceph: 4 OSDs on system-disk partitions, replica 3 / min_size 2, ~155 GiB stored, ~114 GiB real PVC usage |
| | | w1 .156, w2 .157 (4 CPU / 12 GB, TWSC 256 GB SATA SSD) | Degraded disks, see below |
| | | w3 .158 (4 CPU / 16 GB, WD SN770 500 GB NVMe) | Healthy |
| | | w4 .159 (12 CPU / 64 GB, Samsung 970 EVO Plus 1 TB NVMe) | Healthy; also has an NVIDIA card (ignored) |
| `spark` | Standalone RKE2 | DGX Spark 10.96.10.160 (`spark.bal.949x.net`, arm64 GB10) | vLLM, gpu-operator, local-path, tailscale. Config in `clusters/spark/`, `apps/*/settings/spark/` |

### Disk health (SMART, 2026-11-25)

| Node | Result |
| --- | --- |
| w1 | SMART passes, 0 media errors. SATA link resets / CRC errors, write timeouts. I/O errors today crashed Ceph mon-j / osd-0. Wear 84% |
| w2 | Same pattern. Wear 94% |
| w3, w4 | Healthy |

Owner decision: **do not replace** the w1/w2 drives. Keep them as is.

### Backup, network, GitOps

| Area | Current state |
| --- | --- |
| Backup target | TrueNAS 10.96.10.2 (`nas.bal.949x.net`, pool `nas-b01-pool1`) serves MinIO S3 at `s3.bal.949x.net:9000` (region `bal`). It is the only backup target today |
| NFS | TrueNAS exports media/downloads, used by Plex and the *arr apps |
| GitOps (infra) | Each cluster has its own Argo CD. Infra apps in this repo: `apps/argocd-apps/helm`, per-cluster values `apps/<app>/settings/<instance>/<instance>-<app>-helm-values.yaml`, `instance` key |
| GitOps (workloads) | Separate repo `niklasfrick/app-settings`: `workload-apps` app-of-apps, same instance pattern, only the `zendo` instance today |
| Secrets | External Secrets + Infisical (`infisical-secret-store`, project homelab/prod) |
| DNS (Cloudflare) | Unproxied wildcards `*.apps.949x.net` to 10.96.211.100 (zendo internal gateway) and `*.apps-omni.949x.net` to 10.96.210.100. External apps (plex.949x.net, seerr.949x.net, analytics-u1.949x.net) are Cloudflare-proxied to zendo external-gateway 10.96.211.200 (target `external-gateway.949x.net`) |
| Valheim | LBs 10.96.211.201-203 (UDP, players use IPs) |
| BGP | Cilium ASN 65020 <-> UDM-SE 10.96.10.1 ASN 65000 (`misc/network/unifi-config/bgp.conf`) |

---

## Target state

Cluster `k3s-bal-1`.

### OS and distro

| Item | Choice |
| --- | --- |
| OS (non-DGX) | Ubuntu 24.04 LTS, HWE kernel (`linux-generic-hwe-24.04`) |
| OS (DGX) | DGX OS 7.6.0 (24.04-based), fresh install from the NVIDIA Spark recovery image |
| Distro | k3s, pinned exact version, Renovate bumps, rolled out by system-upgrade-controller (servers before agents). The DGX has its own SUC plan so an offline DGX does not block upgrades |
| Datastore | Embedded etcd |
| Reboots / patching | kured for reboots; unattended-upgrades security-only |

### Node roles

| Node | Role | Notes |
| --- | --- | --- |
| cp1, cp2, cp3 | Server, schedulable forever | `system-reserved` / `kube-reserved` ~1 CPU / 2 GB each; memory limits enforced on all workloads. Add etcd disk latency alerts: `etcd_disk_wal_fsync_duration_seconds`, `etcd_disk_backend_commit_duration_seconds` |
| w1, w2 | Agent, label `homelab/disk-health=degraded` | Single-replica TopoLVM workloads (Plex, Valheim, *arr configs, Seerr, Tautulli, Grafana etc.) must avoid them. CNPG instances and stateless pods are allowed |
| w3, w4 | Agent | w4 is the pinned node for Plex and Valheim (label-based pin) |
| omni-local box | Agent | After Omni is decommissioned |
| DGX | Agent, tainted (e.g. `dedicated=gpu:NoSchedule`) | Never hosts TopoLVM volumes; model cache is disposable |

### DGX handling

- `dgx-out`: label `homelab/state=out` (alerts ignore NotReady for that label), cordon, drain, `systemctl disable --now k3s-agent`. The Node object is kept.
- `dgx-in`: reverse of `dgx-out`.
- Keep `/etc/rancher/node/` and the node name so the node can rejoin. Never delete the Node object.
- k3s auto-detects nvidia-container-runtime. Keep the k3s `runtimes` component (provides the `nvidia` RuntimeClass).
- GPU Operator with `driver.enabled=false`, `toolkit.enabled=false`.
- While the DGX is out, LLM apps simply return errors (no cloud fallback).
- LiteLLM reaches vLLM via an in-cluster Service, not 10.96.10.160.

<a id="k3s-server-config"></a>

### k3s server config (identical on all servers)

| Key | Value |
| --- | --- |
| `flannel-backend` | `none` |
| `disable-network-policy` | `true` |
| `disable-kube-proxy` | `true` |
| `disable` | `[servicelb, traefik, local-storage]` |
| Kept | Bundled CoreDNS and metrics-server |
| `kube-controller-manager-arg`, `kube-scheduler-arg` | `bind-address=0.0.0.0` (knowingly deviates from CIS checks) |
| `etcd-expose-metrics` | `true` (same CIS deviation) |
| `tls-san` | Includes the VIP name |

### etcd snapshots

| Setting | Value |
| --- | --- |
| Target | `etcd-s3`, bucket `k3s-bal-1-etcd-snapshots`, folder `k3s-bal-1` |
| Schedule / retention | Every 6 h, retention 28. **Hourly during migration** while only 2 servers exist |
| TLS / addressing | `etcd-s3-endpoint-ca` for the private CA; `bucket-lookup-type: path` |
| Restore | Documented `k3s server --cluster-reset --cluster-reset-restore-path=...` procedure |

### API endpoint and networking

| Item | Value |
| --- | --- |
| API VIP | kube-vip (ARP, control-plane only) **10.96.10.170** -> `k3s-bal-1.bal.949x.net` |
| kube-vip manifest | Placed in `/var/lib/rancher/k3s/server/manifests/` so it runs before CNI |
| Cilium install | Installed once by Ansible via helm (same chart version/values as the repo), then adopted by Argo CD |
| Cilium API access | `k8sServiceHost: k3s-bal-1.bal.949x.net`, `k8sServicePort: 6443` (not the k3s loopback LB) |
| Cilium features | kube-proxy replacement, WireGuard, Hubble, Gateway API, BGP |
| BGP | Local ASN **65021**, peering with UDM ASN 65000 |
| LB IPAM pools | Internal **10.96.212.100-150**; external **10.96.212.200-250**; later takeover of **10.96.211.200-203** |
| CIDRs | Pod **10.21.0.0/16**, service **10.22.0.0/16**. Node IPs unchanged |

Bootstrap order: k3s cluster-init on first server -> kube-vip VIP up (node NotReady) -> Cilium via helm -> nodes Ready -> Argo CD.

### Storage

| Item | Choice |
| --- | --- |
| Default StorageClass | **TopoLVM** on LVM thin pools (enables CSI snapshots) |
| Disk layout | Root LV ~60 GB, `/var/lib/rancher` LV ~40 GB, rest of VG = thin pool |
| Thin pool size | ~140 GB on 256 GB nodes, ~350 GB on w3, ~800 GB on w4 |
| Overprovisioning | Modest (~2x). Alert on thin pool >80% |
| DGX | No TopoLVM |
| Bulk / media | NFS (csi-driver-nfs / direct NFS) from TrueNAS |
| Not used | Ceph, iSCSI |

### Backups

- Velero (CSI snapshots + data mover to MinIO) covering **all** stateful namespaces.
- CNPG via the **barman-cloud plugin** (replacing in-tree `barmanObjectStore`), new buckets `k3s-bal-1-<app>-cnpg-cluster-backup`. Never let old and new CNPG write the same bucket path.
- TrueNAS: offsite Cloud Sync of the backup buckets (e.g. B2/Hetzner) plus a ZFS snapshot of the S3 dataset before every cutover step.

### Observability

- One stack: kube-prometheus-stack, Thanos, Loki, Tempo, Grafana, Alloy, with fresh `k3s-bal-1-*` buckets.
- No history migration. Old buckets expire via existing lifecycle rules.
- Grafana PVC restored only if it holds hand-made dashboards.
- Disk health: smartmontools + smartctl exporter on all nodes. Alerts on wear >80%, pending/reallocated sectors, rising CRC/link resets, kernel `I/O error` (Loki), thin pool >80%.

### Platform apps on k3s-bal-1

Cilium (+config), gateway-api-crds, cert-manager (Cloudflare DNS-01), external-secrets (new Infisical Universal Auth machine identity, bootstrap secret created manually), external-dns (own `txt-owner-id`, proxied set per HTTPRoute via annotation, not globally), Argo CD (single), TopoLVM, snapshot-controller, Velero, cloudnative-pg + barman-cloud plugin, kube-prometheus-stack, thanos, loki, tempo, grafana, alloy, otel-ebpf, node-feature-discovery, intel-gpu-resource-driver (DRA, Plex), intel-xpumd, gpu-operator, vllm, tailscale-operator, system-upgrade-controller, kured, smartctl exporter, kube-vip.

#### Tailscale fallback route for Steg (10.97.0.0/16)

The Steg site (single-node `k3s-ste-1`) runs its own tailscale-operator Connector `k3s-ste-1-local-networks-subnet-router`, which advertises `10.97.0.0/16`. The k3s-bal-1 tailscale-operator-config values must also advertise the identical prefix `10.97.0.0/16` in `subnetRouter.advertiseRoutes`, alongside the Balzers routes. If the Steg Pi or its connector is down, Steg's LAN (NAS, UniFi) stays reachable through Balzers and the UniFi Site Magic mesh.

- Tailscale fails over only between identical prefixes. Overlapping prefixes of different lengths use longest-prefix match and never fall back.
- Default active-passive mode makes the connector that joined the tailnet **first** the primary. There is no per-router priority (MagicRoute is beta). Failover takes about 15 s.
- Do **not** add `10.97.0.0/16` to the old zendo/omni-local connectors. They are older, would become primary and hairpin all Steg traffic via Balzers. Branch `feat/tailscale-route-steg` stays unmerged for this reason.
- Add the route only on k3s-bal-1, **after** the Steg connector exists, so Steg stays primary. If k3s-bal-1 comes up first, Balzers becomes primary: reachable but hairpinned. Fix by re-creating the Balzers Connector after the Steg one is online.
- Same caveat if the Steg connector is re-created later (Pi rebuild): Balzers becomes primary until the Balzers Connector is re-created.
- SNAT is on by default, so the return path via the mesh works.
- Unverified: whether operator-managed Connectors behave identically for HA.
- Docs: https://tailscale.com/docs/how-to/set-up-high-availability, https://tailscale.com/docs/features/route-selection

### Ansible

Location: `clusters/k3s-bal-1/ansible/` (inventory plus roles). Run from the laptop via `just` recipes, consistent with the existing justfile.

| Role | Purpose |
| --- | --- |
| `os-baseline` | Ubuntu baseline |
| `lvm-topolvm` | LVM layout and thin pool |
| `k3s` | Own small role (not k3s-io/k3s-ansible) |
| `kube-vip` | VIP manifest |
| `cilium-bootstrap` | One-time helm install |
| `smartmontools` | SMART monitoring |
| `dgx` | In/out playbooks (`dgx-in`, `dgx-out`), baseline, toolkit check, k3s agent, taint |

### Data movement rules

| Data | Rule |
| --- | --- |
| CNPG | Bootstrap `recovery` from the old zendo barman bucket (old serverName = cluster name). New backups go to the new bucket |
| PVC apps | Velero backup on zendo, restore on k3s-bal-1 with storage class mapping `ceph-block` -> TopoLVM class. zendo's Velero bucket is added to k3s-bal-1 Velero as a second **read-only** BSL |
| Redis (litellm cache, open-webui websocket state) | Not migrated, start empty |
| Prometheus TSDB | Not migrated |
| Loki / Thanos / Tempo | Fresh |

### app-settings repo changes (instance `k3s-bal-1`)

- New `workload-apps/settings/k3s-bal-1/` and per-app settings.
- Remove hard-coded `ceph-block` (Plex, Valheim) -> default class.
- Replace node pins on `t3s-zendo-w4` (Plex preferred affinity, Valheim hard nodeSelector) with a label-based pin to w4.
- Drop the Plex `PLEX_UID/GID=0` Talos workaround (use the `render` group).
- LiteLLM backends -> in-cluster vLLM Service.
- CNPG recovery + new buckets.
- Update AppProject `workloads` namespace list.
- Copy `ZENDO_`-prefixed Infisical keys to neutral names: `/sonarr/ZENDO_SONARR_API_KEY`, `/radarr/ZENDO_RADARR_API_KEY`, `/umami/ZENDO_APP_SECRET`, plus any others found. Delete the old ones at decommission.

---

## Decisions

| Decision | Choice | Why |
| --- | --- | --- |
| Distro | k3s (not RKE2 / kubeadm) | Small, simple, embedded etcd, easy to automate with a small own Ansible role |
| OS | Ubuntu 24.04 everywhere, DGX OS 7.6.0 on the DGX | DGX OS 7.6 is 24.04-based, so one OS family and kernel line across all nodes |
| Storage | TopoLVM on LVM thin pools, not Ceph | Ceph on 256 GB SATA system disks is unstable and heavy; TopoLVM is simple and gives CSI snapshots |
| TrueNAS role | Backup (S3) and NFS, not block | No iSCSI; keeps node storage local and TrueNAS simple |
| Migration style | Rolling, group by group | Cuts risk; each group has a rollback until zendo cleanup |
| Control plane | Servers stay schedulable | Only 3 small nodes; reservations and memory limits protect etcd |
| w1/w2 drives | Kept, not replaced | Owner decision; mitigated by the degraded label, disk-health alerts, backups |
| DGX out | Apps return errors, no cloud fallback | Keeps scope small; no external dependency |
| curaops | Out of scope, undeployed | Redeploy fresh later (see [Not carried over](#not-carried-over)) |
| Observability | Fresh stack, no history migration | History is not worth the effort; old buckets expire by lifecycle |
| CNPG backups | barman-cloud plugin, new buckets | In-tree barmanObjectStore is being replaced; avoids path collisions |
| Cilium bootstrap | Ansible helm once, then Argo CD adopts | Cluster needs CNI before Argo CD can run |
| Steg route fallback | k3s-bal-1 Connector also advertises `10.97.0.0/16` (decided 2026-12-13) | Steg LAN stays reachable via Balzers and Site Magic when the Steg connector is down. Identical prefix is required for failover. Only on k3s-bal-1, never on the older zendo/omni-local connectors (they would become primary and hairpin). See [Tailscale fallback route](#tailscale-fallback-route-for-steg-1097016) |

---

## Per-app cutover procedure

Applies to every app.

1. On zendo: set the app's PVs to `Retain` and disable automated sync for that Application. (Argo prune+selfHeal would otherwise delete PVCs; `ceph-block` reclaim is `Delete`.)
2. Scale the old app to 0.
3. Final Velero / CNPG backup + ZFS snapshot.
4. Enable the app on k3s-bal-1 and restore.
5. Verify.
6. For internal apps: create a per-app Cloudflare A record (unproxied, -> 10.96.212.100). A specific record overrides the wildcard.
7. Remove from zendo only after **7 days** OK.

**Gate:** step 5 verified before step 6; 7 days OK before step 7.
**Rollback (until step 7):** delete the DNS record, scale zendo back up.

Notes:
- "Parking" (scaled to 0 + backed up) is allowed.
- Never run two instances of the *arr apps at once (shared NFS dirs).

---

## App groups

Dependency-safe: no cross-cluster in-cluster calls. G3 (curaops) was removed.

| Group | Apps |
| --- | --- |
| G1 Platform | See [Platform apps](#platform-apps-on-k3s-bal-1) |
| G2 AI | litellm, docling, open-webui (together with the DGX window) |
| G4 Media automation | prowlarr, sonarr, radarr, sabnzbd, bazarr, configarr, tautulli |
| G5 External | plex, seerr, umami |
| G6 Valheim | 3 worlds |

---

## Phases

Step-by-step execution, owners and progress: [runbook](k3s-bal-1-runbook.md).

<a id="phase-0"></a>

### Phase 0: Preparation

Repo + TrueNAS only, no cluster impact.

- Ansible + justfile for k3s-bal-1.
- Infra values `apps/*/settings/k3s-bal-1/` + `apps/argocd-apps/settings/k3s-bal-1/`.
- Move useful spark values (gpu-operator, vllm) to k3s-bal-1.
- app-settings instance `k3s-bal-1` (see [changes](#app-settings-repo-changes-instance-k3s-bal-1)).
- Infisical: neutral keys + new machine identity.
- TrueNAS buckets `k3s-bal-1-*`: velero, loki, thanos, tempo, etcd-snapshots, cnpg for litellm / open-webui / umami.
- TrueNAS offsite Cloud Sync configured; verify ZFS snapshot of the S3 dataset works.
- UDM: BGP peer block for ASN 65021 (nodes .151-.153, .156-.160, .101).
- Verify during build: containerd 2.x template must be `config-v3.toml.tmpl` using `{{ template "base" . }}`.
- Verify during build: CDI enabled in k3s containerd (needed for Intel DRA).
- Verify during build: GPU operator values on k3s / DGX OS 7.6.

**Gate:** Ansible dry-run and repo values reviewed; buckets exist; offsite sync and ZFS snapshot verified.
**Rollback:** nothing to roll back (no cluster impact).

<a id="phase-1"></a>

### Phase 1: Free cp2/cp3, bootstrap k3s-bal-1

- Omni etcd snapshot.
- Scale zendo control plane 3 -> 1 (cp1 stays) via Omni.
- Install Ubuntu on cp2, cp3; Ansible baseline.
- k3s cluster-init on cp2 + kube-vip + Cilium.
- cp3 joins as 2nd server.
- Bootstrap Argo CD; G1 platform syncs.
- Add zendo Velero BSL (read-only).
- Add missing zendo namespaces (bazarr, prowlarr, sabnzbd, configarr) to zendo Velero backups. Backups are taken at migration time, not before.

Warning: **2-member etcd (zero fault tolerance) until Phase 5.** Hourly etcd snapshots until then.

**Gate:** both nodes Ready, VIP reachable, etcd snapshot to MinIO succeeds, G1 healthy, zendo still healthy on 1 control plane.
**Rollback:** re-add the machines to the zendo control plane in Omni before wiping them.

<a id="phase-2"></a>

### Phase 2: Move groups onto cp2/cp3

Capacity: ~15 of 24 GB RAM on cp2/cp3.

<a id="phase-2a"></a>

#### 2a. Undeploy curaops from zendo

- Undeploy curaops (frees Ceph). Keep its buckets (see [Not carried over](#not-carried-over)).

**Gate:** Ceph healthy, curaops buckets intact.
**Rollback:** redeploy from git on zendo.

<a id="phase-2b"></a>

#### 2b. G4 media automation

First real-data restore; acts as the rehearsal.

- Run the [cutover procedure](#per-app-cutover-procedure) for prowlarr, sonarr, radarr, sabnzbd, bazarr, configarr, tautulli.

**Gate:** apps working on k3s-bal-1, NFS paths correct, only one instance of each *arr running.
**Rollback:** delete DNS records, scale zendo back up.

<a id="phase-2c"></a>

#### 2c. DGX window + G2

- Wipe the DGX with the recovery USB: download from nvidia.com (DGX Spark recovery software), run `CreateUSBKeyMacOS.sh` on a >=16 GB stick, UEFI restore defaults, boot override, START RECOVERY. This erases the SSD and updates firmware.
- First-boot setup at the console.
- Ansible `dgx` role: baseline, toolkit check, k3s agent, taint.
- vLLM on k3s-bal-1.
- Move litellm, docling, open-webui (cutover procedure; CNPG recovery for litellm / open-webui; Redis starts empty).

AI apps are offline during reinstall and model download (hours).

**Gate:** DGX Ready and tainted, vLLM serving, LiteLLM reaches it via in-cluster Service, AI apps verified.
**Rollback:** the old spark RKE2 install is gone after the wipe; roll back the apps on zendo only (zendo LiteLLM backends need the DGX again, so AI stays degraded until the DGX is back).

<a id="phase-3"></a>

### Phase 3: Final-window rehearsal

- Restore Plex, Seerr, umami and all 3 Valheim worlds from zendo backups into scratch namespaces on k3s-bal-1 (no LB IPs, no routes).
- Verify Plex DB, Valheim `.db` / `.fwl` integrity, umami DB recovery.
- Delete scratch namespaces.

**Gate:** all Phase 2 apps past 7 days and removed from zendo; rehearsal restores verified.
**Rollback:** delete scratch namespaces; zendo untouched.

<a id="phase-4"></a>

### Phase 4: Final window

Downtime ~2-3 h for Plex, Seerr, umami, Valheim.

- Scale G5 + Valheim to 0.
- Final Velero + umami CNPG backup + ZFS snapshot.
- Delete zendo external-gateway and Valheim services (frees .200-.203).
- **Point of no return:** tear down Rook-Ceph.
- Remove w3, w4 from Omni; install Ubuntu; join as agents.
- Add 10.96.211.200-203 to the k3s-bal-1 external pool. Only after zendo has released them: never both advertise the same /32.
- Restore umami (CNPG recovery), Seerr, Plex (w4, Intel iGPU via DRA), Valheim (w4).
- External gateway on .200 (UDM port forward / `external-gateway.949x.net` unchanged).
- Verify externally: Cloudflare-proxied hosts, Valheim IPs.
- Repoint `*.apps.949x.net` wildcard -> 10.96.212.100.
- Delete `*.apps-omni.949x.net`.

**Gate:** Phase 3 passed; fresh backups and ZFS snapshot confirmed before Ceph teardown.
**Rollback:** only before the point of no return: scale G5 + Valheim back up on zendo, restore the gateway/services. After it, the only path is restore from backup on k3s-bal-1.

<a id="phase-5"></a>

### Phase 5: Clean-up

- w1, w2 join as agents (label `homelab/disk-health=degraded`).
- Delete zendo in Omni; wipe cp1; join as 3rd server. etcd is fault tolerant again -> snapshots back to 6 h.
- Decommission Omni.
- Wipe the omni-local box -> agent.
- UDM: remove old BGP peers.
- Revoke zendo / omni-local Infisical identities; delete `ZENDO_` keys.
- Remove `clusters/{zendo,omni-local,spark}`, `apps/{omni,rook-ceph,local-path-provisioner,...}` and old instance values in both repos.
- Old buckets expire by lifecycle rules (curaops buckets kept).

**Gate:** 3-server etcd healthy, all workloads healthy on k3s-bal-1, a fresh Velero backup of every stateful namespace exists.
**Rollback:** none for the old clusters (already wiped). Recovery is restore from Velero / CNPG / etcd snapshots.

---

## Not carried over

| Item | Reason / note |
| --- | --- |
| rook-ceph | Replaced by TopoLVM |
| omni, omni-bmip (bare-metal-infra-provider), siderolabs OCI repo | Talos management, not needed on k3s |
| local-path-provisioner | Replaced by TopoLVM |
| kubelet-serving-cert-approver | k3s signs kubelet serving certs |
| clickhouse-operator | Dropped |
| twingate | Dropped |
| internal-ingress-nginx | Dropped |
| Minecraft (`savier-schnuppertag`) | Dropped |
| kubecon-guestpods (+ `guestpods.cloud` gateway listeners) | Dropped |
| **curaops** | Undeploy completely; redeploy later fresh. Keep buckets `zendo-curaops-backend-cnpg-cluster-backup` and `zendo-curaops-backend-data`, exempt from cleanup |

Note: curaops sets `SPRING_JPA_HIBERNATE_DDL_AUTO=create`, which drops the schema on every start. This must be fixed before any future redeploy if data should persist.

---

## Risks

| Risk | Mitigation |
| --- | --- |
| 2-member etcd window (Phase 1 to 5): zero fault tolerance | Hourly etcd snapshots to MinIO; tested restore procedure; avoid unnecessary reboots of cp2/cp3 |
| w1/w2 degraded disks | Do not replace (owner decision); `homelab/disk-health=degraded` label keeps single-replica volumes off them; SMART/CRC/I/O error alerts |
| Ceph instability on zendo during migration | Do not reboot or drain w1/w2 until fresh backups exist |
| Single backup target (TrueNAS MinIO) until offsite sync works | Set up offsite Cloud Sync in Phase 0; ZFS snapshot before every cutover step |
| Point of no return in Phase 4 (Ceph teardown) | Phase 3 rehearsal; verified fresh backups and ZFS snapshot before teardown |
| Plex needs the Intel iGPU node | Pin Plex to w4 by label; DRA + CDI verified in Phase 0 |
| IP takeover (.200-.203) must not overlap | Delete zendo gateway/Valheim services first; add IPs to the k3s-bal-1 pool only after; never both advertise the same /32 |

---

## Open verification items

All are "Verify during build". The runbook step tagged 🔎 OV-n resolves each one; record the answer here.

- **OV-1** containerd 2.x template must be `config-v3.toml.tmpl` using `{{ template "base" . }}`. _Answer: open._
- **OV-2** CDI enabled in k3s containerd (needed for Intel DRA). _Answer: open._
- **OV-3** GPU operator values on k3s / DGX OS 7.6 (`driver.enabled=false`, `toolkit.enabled=false`; `nvidia` RuntimeClass from the k3s `runtimes` component). _Answer: open._
- **OV-4** ZFS snapshot of the S3 dataset works as a pre-cutover step. _Answer: open._
- **OV-5** Any additional `ZENDO_`-prefixed Infisical keys beyond the three known ones. _Answer: open._
