# Site Steg: k3s-ste-1

**Status: planned, not started (2026-12-13)**

Progress is tracked only in the runbook: [`k3s-ste-1-runbook.md`](k3s-ste-1-runbook.md). This plan is the reference (what and why). The short bootstrap order is in [`clusters/k3s-ste-1/README.md`](../../clusters/k3s-ste-1/README.md).

Goal: a second site, Steg ("ste"), with its own small Kubernetes cluster `k3s-ste-1`. Its only real job is a **second, independent S3 target**: MinIO AIStor at `https://s3.ste.949x.net:9000` (region `ste`), with data on a Synology NAS at Steg. Consumers at Balzers write to it directly, as a separate target. There is no replication or mirroring from `s3.bal.949x.net`.

---

## Contents

1. [Decisions](#decisions)
2. [Architecture](#architecture)
3. [Network](#network)
4. [k3s](#k3s)
5. [Cilium](#cilium)
6. [Storage](#storage)
7. [S3 (AIStor)](#s3-aistor)
8. [S3 conventions](#s3-conventions)
9. [GitOps and secrets](#gitops-and-secrets)
10. [Backups](#backups)
11. [Risks](#risks)
12. [Open DECIDE items](#open-decide-items)
13. [Open verification items](#open-verification-items)
14. [Out of scope](#out-of-scope)

---

## Decisions

Owner decisions are final. Rows marked **DECIDE** are defaults that the owner can still change (see [Open DECIDE items](#open-decide-items)).

| Area | Choice | Why |
| --- | --- | --- |
| Hardware | Raspberry Pi 4, 8 GB, booting from a USB SSD | Owner decision. Already owned, low power, enough for a lean cluster plus one MinIO |
| NAS | Synology DS213+, 2 disks (about 2 TB each, to be verified), fully wiped | Owner decision. Holds the S3 data over NFS |
| OS | **Ubuntu Server 24.04 LTS** arm64, Raspberry Pi preinstalled image | Same OS line as k3s-bal-1. Longest field record for k3s + Cilium on the Pi 4, and supported until 2029 (standard) / 2034 (ESM). 26.04.1 LTS would also work (newer kernel, support until 2031), but it needs a Pi 4 bootloader from 2022-11-25 or later and has less field time with this stack. Revisit at the next LTS upgrade |
| First boot | cloud-init (`user-data`, `network-config`) on the `system-boot` partition | Reproducible: hostname, user, SSH key, static IP, packages, swap off |
| Boot | EEPROM `BOOT_ORDER` USB first, bootloader updated to latest | Boot from SSD. SD cards wear out |
| Kernel cmdline | `cgroup_memory=1 cgroup_enable=memory` in `/boot/firmware/cmdline.txt` | k3s needs the memory cgroup |
| Distro | k3s **v1.36.7+k3s1**, single server, default SQLite datastore | One node, so no etcd. 1.36 is the newest Kubernetes minor that Cilium 1.20 is tested with (1.33-1.36). k3s 1.37.3 exists but is untested with Cilium 1.20 |
| CNI | Cilium **1.20.5** (same chart as the other clusters): kube-proxy replacement, Gateway API, LB IPAM, **L2 announcements** | Owner wants Cilium and Gateway API. There is no BGP router at Steg, so LB IPs are announced by ARP (CiliumL2AnnouncementPolicy) |
| CIDRs | Pod **10.31.0.0/16**, service **10.32.0.0/16** | No overlap with omni-local (10.11/10.12), zendo (10.111/16, 10.112/12), k3s-bal-1 (10.21/10.22), spark (RKE2 defaults 10.42/10.43), Balzers LAN 10.96/16 or Steg LAN 10.97/16 |
| S3 software | MinIO **AIStor**, `aistor-operator` 6.3.1 + `aistor-objectstore` 1.2.0 from `https://helm.min.io/` | Same product as `s3.bal.949x.net`. Images are multi-arch (arm64 checked 2026-12-13) |
| S3 license | AIStor **Free** (single node), license JWT in Infisical | Owner decision. Free covers standalone (single-node) deployments only |
| S3 layout | Single node, single drive (SNSD) on one NFS volume | MinIO tolerates NFS only in single-drive mode. One NAS volume, so one drive |
| S3 exposure | Own LoadBalancer Service on **10.97.10.201:9000**, TLS terminated by MinIO itself with a Let's Encrypt cert (cert-manager, DNS-01) | Large uploads go straight to MinIO, without Envoy in the path on a Pi. Same URL shape as Balzers (`s3.bal.949x.net:9000`) |
| UIs | Argo CD and the AIStor Console via the Cilium Gateway (**10.97.10.200**) and a `*.ste.949x.net` wildcard cert | Same pattern as the other clusters' internal gateways |
| NFS | csi-driver-nfs 4.13.6, StorageClasses `nfs-csi-retain` / `nfs-csi-delete`, server by **IP** | Same chart and class names as the other clusters. IP, not name, so storage still mounts when the internet link (Cloudflare DNS) is down |
| DNS | Cloudflare, unproxied A records with private IPs, created by hand. No external-dns | Four static records. Same pattern as `*.apps.949x.net` |
| Certificates | cert-manager with the existing global `letsencrypt-prod` ClusterIssuer (Cloudflare DNS-01) | Already in `global-cert-manager-helm-values.yaml` |
| GitOps | Own Argo CD on the Pi, instance key `k3s-ste-1`, app-of-apps like the other clusters | Independent site: no cross-site dependency on Balzers' Argo CD |
| Secrets | External Secrets + Infisical, **new machine identity** for k3s-ste-1 | Can be revoked on its own. Keys follow the repo convention (`K3S_STE_1_` = this cluster only, `GLOBAL_` = shared by consumers) |
| Network layout | Server subnet **10.97.10.0/24** (owner confirmed). Host IPs: decided (D1, 2026-12-13), table below | Subnet and gateway, NAS, Pi and LB IPs are decided |
| Inter-site | UniFi Site Magic (mesh) between Balzers and Steg | Owner decision. Primary site-to-site path. Tailscale (own subnet router on the Pi) is the independent access path, see D2 |

---

## Architecture

```text
 Balzers (10.96.0.0/16)                       Steg (10.97.0.0/16)
 ----------------------                       ----------------------------------------------
 consumers (k3s-bal-1, zendo,     UniFi        Pi 4 "k3s-ste-1" 10.97.10.101 (eth0, 1 GbE)
 laptops, mc) ------------------ Site Magic -->  k3s v1.36 (SQLite), Cilium 1.20 (KPR, L2)
                                                 |- L2 LB 10.97.10.200 Gateway "internal-gateway"
                                                 |     *.ste.949x.net (wildcard LE cert)
                                                 |     argocd.ste.949x.net -> argocd-server
                                                 |     s3-console.ste.949x.net -> AIStor Console
                                                 |- L2 LB 10.97.10.201:9000 Service "s3-ste"
                                                 |     -> MinIO pod :9000 (TLS by MinIO, LE cert)
                                                 |- AIStor ObjectStore "s3" (1 server, 1 drive)
                                                 |     PVC nfs-csi-retain --NFS--+
                                                 |                               |
                                              Synology DS213+ 10.97.10.2  <------+
                                                 RAID 1, /volume1/k8s-csi-driver-nfs/k3s-ste-1
```

Apps on k3s-ste-1 (Argo CD, `apps/argocd-apps/settings/k3s-ste-1/`):

| App | Namespace | Notes |
| --- | --- | --- |
| gateway-api-crds | kube-system | Same vendored chart and values as the other clusters |
| cilium (+cilium-config) | kube-system | Instance values override the Talos parts of the global values. Config: one LB pool, L2 policy, internal gateway, no BGP |
| external-secrets | external-secrets | Global values (ClusterSecretStore `infisical-secret-store`) |
| cert-manager | cert-manager | Global values plus a small instance file that turns off the ServiceMonitor (no Prometheus here) |
| argocd | argocd | Global values, `argocd.ste.949x.net` |
| csi-driver-nfs | csi-driver-nfs | Synology share |
| aistor-operator | aistor-operator | License from Infisical via ExternalSecret in the instance values (`extraResources`) |
| aistor-objectstore (+aistor-config) | aistor-objectstore | ObjectStore `s3`. Config chart: root credentials ExternalSecret, Certificate, S3 LB Service, Console HTTPRoute + BackendTLSPolicy |

Resource budget: every new workload has a memory limit. Rough steady state is about 3 GB of the 8 GB: k3s about 600 MB, Cilium agent + Envoy + operator about 700 MB, Argo CD about 1 GB, MinIO 0.5-2 GB, the rest is small.

---

## Network

The server subnet **10.97.10.0/24** and the host IPs in it (gateway .1, NAS .2, Pi .101, LB pool .200-.220 with Gateway .200 and S3 .201) are **decided** (D1, 2026-12-13). This table is the single source: if a host IP changes, edit it here first, then every file that repeats the IP (`grep -rn "10.97.10" apps clusters`), then the DNS records.

| Item | Value | Where it is used |
| --- | --- | --- |
| Steg supernet | 10.97.0.0/16 | UniFi; Tailscale subnet router on k3s-ste-1 |
| Server subnet | **10.97.10.0/24** (decided) | UniFi network (VLAN DECIDE) |
| Gateway / resolver | **10.97.10.1** (proposal) | `clusters/k3s-ste-1/cloud-init/network-config` |
| NAS | **10.97.10.2** (proposal, `nas.ste.949x.net`) | DSM static IP or DHCP reservation; `apps/csi-driver-nfs/settings/k3s-ste-1/` |
| Pi | **10.97.10.101** (proposal, `k3s-ste-1.ste.949x.net`) | `cloud-init/network-config`; DSM NFS rule |
| Cilium LB pool | **10.97.10.200-10.97.10.220** (proposal) | `apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-config-helm-values.yaml`. Must be outside the DHCP range |
| Internal gateway | **10.97.10.200** | same file |
| S3 | **10.97.10.201** | `apps/aistor/settings/k3s-ste-1/k3s-ste-1-aistor-config-helm-values.yaml` |
| DHCP range | anything that excludes .1-.20, .100-.120 and .200-.220 | UniFi |

### DNS (Cloudflare, unproxied, user step)

| Record | Type | Value |
| --- | --- | --- |
| `*.ste.949x.net` | A | 10.97.10.200 |
| `s3.ste.949x.net` | A | 10.97.10.201 |
| `nas.ste.949x.net` | A | 10.97.10.2 |
| `k3s-ste-1.ste.949x.net` | A | 10.97.10.101 |

The specific records win over the wildcard. `argocd.ste.949x.net` and `s3-console.ste.949x.net` use the wildcard.

**No DNS search domain on the Pi.** `network-config` sets no `search: [ste.949x.net]` on purpose. Pods use `ndots:5` and inherit the node's search list, so `github.com` would first be tried as `github.com.ste.949x.net`, which the wildcard answers with 10.97.10.200. Every external name (GitHub, `eu.infisical.com`, ACME) would then resolve to the gateway. Runbook P3.2 (host) and P4.3 (pod) check that `github.com` resolves to a public IP.

**systemd-networkd leaves Cilium alone.** `user-data` writes `/etc/systemd/networkd.conf.d/90-cilium.conf` with `ManageForeignRoutingPolicyRules=no` and `ManageForeignRoutes=no`: otherwise a networkd restart (for example during unattended upgrades) deletes Cilium's routes and ip rules.

### Inter-site routing

UniFi Site Magic routes 10.96.0.0/16 and 10.97.0.0/16 between the sites. L2-announced LB IPs are ordinary addresses in 10.97.10.0/24: the Steg gateway ARPs for them and the Pi answers, so they are reachable from Balzers like any host. Runbook P1 checks both directions; P7 checks the LB IPs.

Tailscale (D2, decided 2026-12-13): k3s-ste-1 runs its own `tailscale-operator` with a Connector `k3s-ste-1-local-networks-subnet-router` that advertises 10.97.0.0/16 directly. Steg is therefore reachable over Tailscale alone, also when Balzers is down. The UniFi Site Magic mesh between Balzers and Steg stays the primary site-to-site path. Branch `feat/tailscale-route-steg` (ad6cb09, routes 10.97.0.0/16 via the Balzers clusters) is **not** to be merged and is left untouched. OAuth keys: `/tailscale/K3S_STE_1_TS_OPERATOR_CLIENT_ID` and `_CLIENT_SECRET` in Infisical (runbook P0.7a).

---

## k3s

Config: [`clusters/k3s-ste-1/k3s/config.yaml`](../../clusters/k3s-ste-1/k3s/config.yaml). Version: [`k3s-version.yaml`](../../clusters/k3s-ste-1/k3s/k3s-version.yaml) (Renovate, `github-releases` k3s-io/k3s).

| Key | Value |
| --- | --- |
| Datastore | default SQLite (`/var/lib/rancher/k3s/server/db/state.db`), no `cluster-init` |
| `flannel-backend` | `none` |
| `disable-network-policy` | `true` |
| `disable-kube-proxy` | `true` |
| `disable` | `[servicelb, traefik, local-storage]` |
| `cluster-cidr` / `service-cidr` / `cluster-dns` | 10.31.0.0/16 / 10.32.0.0/16 / 10.32.0.10 |
| `tls-san` | `k3s-ste-1.ste.949x.net` (node IP is added automatically) |
| `secrets-encryption` | `true` |
| Kubelet | `system-reserved` and `kube-reserved` 250m / 512Mi each, hard eviction at 200 Mi free |
| Kept | Bundled CoreDNS and metrics-server |
| Install | `scripts/install-k3s.sh` on the Pi: prerequisite checks (arm64, cgroup v2 + memory controller, swap off, eth0, NFS client, vxlan and wireguard modules), then `get.k3s.io` with `INSTALL_K3S_VERSION` |
| Upgrades | Manual: bump the pin (Renovate PR, automerge off in `renovate.json`), re-run the install script. No system-upgrade-controller for one node |

---

## Cilium

Values: global `apps/cilium/settings/global-cilium-helm-values.yaml` + [`k3s-ste-1-cilium-helm-values.yaml`](../../apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-helm-values.yaml). Config chart values: [`k3s-ste-1-cilium-config-helm-values.yaml`](../../apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-config-helm-values.yaml).

| Setting | Value | Why |
| --- | --- | --- |
| `k8sServiceHost` / `k8sServicePort` | `127.0.0.1` / `6443` | Agent and operator run in the host network on the only server, so loopback reaches the API with no dependency on the node IP or DNS (the Pi's IP is still a DECIDE proposal). Must change if a second node ever joins |
| `kubeProxyReplacement` | `true` (global) | k3s runs without kube-proxy |
| `bgpControlPlane.enabled` | `false` | No BGP at Steg |
| `l2announcements.enabled` | `true` | ARP for LB IPs |
| `k8sClientRateLimit` | qps 20 / burst 40 | Cilium docs: L2 leases need more API budget than the default 10/20 |
| `devices` | `eth0` | L2 announcements only work on listed devices |
| `cgroup` | `autoMount: true`, `hostRoot: /run/cilium/cgroupv2` (chart defaults) | The global values are the Talos variant |
| `cni.binPath` / `cni.confPath` | chart defaults `/opt/cni/bin` / `/etc/cni/net.d` (not set) | With `flannel-backend: none`, k3s does not set its own CNI dirs, so its containerd uses the standard ones |
| Capabilities | chart defaults (adds `SYS_MODULE`, `SYSLOG` back) | The global list is cut down for Talos |
| `operator.replicas` | 1 | One node |
| WireGuard, Hubble relay, Gateway API | from global values | Unchanged |
| Memory limits | agent 1 Gi, Envoy 512 Mi, operator 256 Mi, Hubble relay 128 Mi | Repo style, small Pi |

cilium-config chart (changed for this site, existing clusters render unchanged):

- New value `bgp.enabled` (default `true`). The three BGP templates only render when it is true. k3s-ste-1 sets it to `false`.
- New template `l2-announcement-policy.yaml`, off by default (`l2Announcement.enabled: false`). k3s-ste-1 enables it on `^eth0$` for every Service with a `cilium-lb-ip-pool` label.
- One pool `internal-lb-ip-pool` 10.97.10.200-220 and the `internal-gateway` on 10.97.10.200 with `*.ste.949x.net`. No external gateway.

---

## Storage

| Item | Choice |
| --- | --- |
| NAS | Synology DS213+ (2013, Freescale QorIQ PowerPC, 512 MB RAM) |
| DSM | **6.2.x is the last release for the DS213+** (no DSM 7). DSM 6.2 reached end of extended life on 2024-10-01: no more security updates. See [Risks](#risks) |
| Wipe | Full wipe: DSM "Erase all data" reset, then fresh DSM 6.2.4 install (runbook P2). A Mode 2 hardware reset only reinstalls DSM and keeps the data, so it is the fallback path, followed by deleting the pool |
| Disks | 2 disks, about 2 TB each (to be verified). SMART extended test before use |
| Pool / volume | RAID 1 (SHR with 2 equal disks is the same), one volume `volume1`, **ext4** (the DS213+ cannot use Btrfs) |
| Share | `k8s-csi-driver-nfs`, sub-folder `k3s-ste-1`. Recycle bin off |
| NFS rule | Host 10.97.10.101 only, read/write, squash **No mapping**, security `sys`, asynchronous **off** (DECIDE D4), "Allow users to access mounted subfolders" **on** |
| NFS version | NFSv4.1 if DSM 6.2 offers it, else NFSv4.0, else NFSv3 (verified in P2, DECIDE D5). Mount options: `hard,noatime,nodiratime,rsize/wsize=262144,nfsvers=4.1` |
| Squash choice | "No mapping" (no root squash): the CSI driver creates per-PVC sub-directories as root, and the kubelet sets group ownership for the MinIO pod (`fsGroup: 1000`). Root squash or "map all users" breaks both. The rule is limited to the Pi's IP |
| HDD hibernation | Off. MinIO touches the drive constantly; spin-up delays cause S3 timeouts |
| StorageClasses | `nfs-csi-retain` (MinIO data), `nfs-csi-delete`. No default class |
| Snapshots | Not available: DSM snapshots need Btrfs. See DECIDE D9 |

---

## S3 (AIStor)

| Item | Value |
| --- | --- |
| Charts | `aistor-operator` 6.3.1 (app `v20261113230251.0.0`), `aistor-objectstore` 1.2.0 ([index](https://helm.min.io/index.yaml), checked 2026-12-13). Renovate never automerges AIStor charts or images (remote site, auto-synced) |
| Namespaces | `aistor-operator`, `aistor-objectstore` |
| ObjectStore | `s3`, pool `pool-0`: `servers: 1`, `volumesPerServer: 1`, PVC `nfs-csi-retain`, size 1800Gi (NFS does not enforce it; set to the measured usable size), `pvcProtection: true` |
| Pod | 250m / 512Mi requested, 2 Gi memory limit, runs as UID/GID 1000, `fsGroupChangePolicy: OnRootMismatch` |
| License | Secret `minio-license` (key `minio.license`) in `aistor-operator`, from Infisical `/minio-aistor-s3-ste/K3S_STE_1_AISTOR_LICENSE`. The operator picks it up automatically |
| Root credentials | Secret `aistor-root-config` (key `config.env`, `export MINIO_ROOT_USER/PASSWORD`), from `/minio-aistor-s3-ste/K3S_STE_1_ROOT_USER` and `K3S_STE_1_ROOT_PASSWORD`. Chart setting `secrets.existingSecret: true`, so no secret is in git |
| TLS | Operator auto-cert stays on (cluster CA, in-cluster names). The Let's Encrypt cert `s3-ste-949x-net-tls` (cert-manager Certificate, DNS-01) is added as an extra server cert, and MinIO selects it by SNI for `s3.ste.949x.net`. AIStor reloads changed certs without restart |
| Region | `MINIO_SITE_REGION=ste` |
| S3 endpoint | `https://s3.ste.949x.net:9000`: LoadBalancer Service `s3-ste`, L2 IP 10.97.10.201, port 9000 to pod port 9000, selected by the pool label `homelab.949x.net/s3-endpoint: s3-ste` |
| Console | `https://s3-console.ste.949x.net`: HTTPRoute on the internal gateway to the operator's console Service, name pinned to `s3-console` with `objectStore.services.console.name` (port 9443, TLS). A BackendTLSPolicy makes Envoy use TLS to the backend and trust the cluster CA (ConfigMap `kube-root-ca.crt`). Fallback: `s3Service.exposeConsole: true` puts 9443 on the S3 IP (MinIO serves the LE cert there too), or port-forward |
| Users | Root only for admin. One read/write user (`GLOBAL_RW_*`) for consumers, created with `mc admin user add` in P7 (DECIDE D8 for its policy) |
| Not used | Site/bucket replication, mirroring, KMS/encryption at rest, SFTP, Prometheus scraping |

---

## S3 conventions

Documented here for consumers. This plan changes no consumer.

| Item | Convention |
| --- | --- |
| Endpoint | `https://s3.ste.949x.net:9000` (public CA, no custom CA bundle needed) |
| Region | `ste` |
| Addressing | Path-style (`s3ForcePathStyle: true`, `bucket-lookup-type: path`, `force_path_style`). No bucket DNS |
| Bucket names | `<consumer>-<purpose>`, the same scheme as Balzers. Examples: `k3s-bal-1-velero-offsite`, `k3s-bal-1-etcd-snapshots-ste`, `k3s-ste-1-smoke-test` |
| Credentials | Infisical `/minio-aistor-s3-ste/GLOBAL_RW_ACCESS_KEY` and `/minio-aistor-s3-ste/GLOBAL_RW_SECRET_KEY` (same key names as `/minio-aistor-s3-bal/`, so a consumer switches by path) |
| Admin only | `/minio-aistor-s3-ste/K3S_STE_1_ROOT_USER`, `K3S_STE_1_ROOT_PASSWORD`, `K3S_STE_1_AISTOR_LICENSE` |
| Lifecycle | Per bucket with `mc ilm rule import ste/<bucket> < misc/s3/30d-retention-policy.json` (or `60d-...`), as at Balzers |
| Bucket creation | By hand with `mc mb` (no IaC for buckets, same as Balzers) |

How a consumer points at it, for example a Velero BackupStorageLocation (compare `apps/velero/settings/zendo/zendo-velero-helm-values.yaml`):

```yaml
- name: minio-aistor-s3-ste
  provider: aws
  bucket: <consumer>-velero-offsite
  config:
    s3Url: https://s3.ste.949x.net:9000
    publicUrl: https://s3.ste.949x.net:9000
    region: ste
    s3ForcePathStyle: true
```

with an ExternalSecret that reads `/minio-aistor-s3-ste/GLOBAL_RW_ACCESS_KEY` / `GLOBAL_RW_SECRET_KEY`. Loki, Thanos and Tempo take `endpoint: s3.ste.949x.net:9000`, `region: ste`, path-style, `insecure: false`.

Throughput expectation: about 30-70 MB/s for large objects. Each byte crosses the Pi's single 1 GbE port twice (in from the client, out to the NAS), and the DS213+ writes RAID 1 on ext4 with a 1 GHz PowerPC CPU. Fine for backups and offsite copies; not for hot data.

---

## GitOps and secrets

| Item | Value |
| --- | --- |
| Argo CD | Own instance on the Pi. `apps/argocd/settings/k3s-ste-1/`: `argocd.ste.949x.net`, no ServiceMonitors |
| GitHub login | New GitHub OAuth app, callback `https://argocd.ste.949x.net/api/dex/callback` (one callback per OAuth app). Infisical `/argocd/K3S_STE_1_GITHUB_OIDC_CLIENT_ID` and `K3S_STE_1_GITHUB_OIDC_CLIENT_SECRET` |
| App-of-apps | `apps/argocd-apps/settings/k3s-ste-1/k3s-ste-1-argocd-apps-helm-values.yaml`, `instance: k3s-ste-1`, `projects.workloads.enabled: false` |
| New Argo templates | `aistor-operator.yaml` (sync wave -1), `aistor-objectstore.yaml` (`SkipDryRunOnMissingResource`, retry) |
| cert-manager template | New opt-in `apps.cert-manager.instanceValues: true` adds an instance values file. Existing clusters do not set it and render unchanged |
| infra AppProject | `https://helm.min.io/` added to `sourceRepos`; `aistor-operator` and `aistor-objectstore` added to `destinations` |
| ESO identity | New Infisical Universal Auth machine identity "k3s-ste-1", project homelab, env prod, read-only. Bootstrap credentials at `/infisical/K3S_STE_1_INFISICAL_CLIENT_ID` and `K3S_STE_1_INFISICAL_CLIENT_SECRET` |
| Branch | Argo CD follows the default branch, so the k3s-ste-1 values must be on `main` before P5 (DECIDE D11) |

---

## Backups

| What | How | Where |
| --- | --- | --- |
| Cluster config | Git (this repo) | GitHub |
| Secrets | Infisical | Infisical |
| k3s state (SQLite, token, TLS, encryption config, node password) | `clusters/k3s-ste-1/scripts/k3s-state-backup.sh`, daily systemd timer, `sqlite3 .backup` (online), **encrypted with `age`** before upload | **DECIDE D6**, default `s3.bal.949x.net` bucket `k3s-ste-1-state-backup` (offsite from the Pi and NAS), written by a dedicated S3 user |
| S3 data at Steg | None. This S3 is itself a secondary target for data whose primary copy lives at Balzers | DECIDE D9 if that changes |
| NAS config | DSM configuration backup file (`.dss`) after P2 | Laptop / Infisical attachment |

Restore of k3s state: before (re)installing k3s, decrypt the archive with the offline `age` key and untar it with `-C /var/lib/rancher/k3s` (it contains `server/...`) plus the node password to `/etc/rancher/node/password`, then run the install script (runbook "Day 2").

### State backup protection

The archive holds the cluster CA keys, the join token and the secrets-encryption key: anyone with it can decrypt every Secret in the datastore and mint cluster-admin credentials. So:

| Item | Choice |
| --- | --- |
| Encryption | `age`, to one recipient. The **public** key is `AGE_RECIPIENT` in `/etc/k3s-state-backup.env` on the Pi and recorded here once generated (P8.2): _`age1...` to fill in_. The script refuses to upload without it |
| Private key | Generated on the laptop with `age-keygen` (P8.2), never on the Pi, never in the repo. Kept in the password manager (item "k3s-ste-1 state backup age key") and in Infisical at `/k3s-ste-1-offline/K3S_STE_1_STATE_BACKUP_AGE_KEY` in a separate project or environment that **no machine identity can read** (accepted by the owner 2026-12-13; created by the user in runbook P0.7b) (the cluster identities read all of `homelab`/`prod`, so it must not go there) |
| S3 user | Dedicated user `k3s-ste-1-state-backup` on `s3.bal`, not the shared `GLOBAL_RW` key. Policy [`misc/s3/k3s-ste-1-state-backup-policy.json`](../../misc/s3/k3s-ste-1-state-backup-policy.json): list/get/put on bucket `k3s-ste-1-state-backup` only, no delete (old backups expire by lifecycle, not by the Pi). Keys in Infisical `/minio-aistor-s3-bal/K3S_STE_1_STATE_BACKUP_ACCESS_KEY` / `K3S_STE_1_STATE_BACKUP_SECRET_KEY` |
| Bucket | Dedicated `k3s-ste-1-state-backup`, lifecycle `misc/s3/60d-retention-policy.json` |

---

## Risks

| Risk | Impact | Mitigation |
| --- | --- | --- |
| **Cilium Envoy on Pi kernels.** `cilium-envoy` uses tcmalloc, which needs 48-bit virtual addresses. Raspberry Pi kernels built with `CONFIG_ARM64_VA_BITS_39` crash it ("MmapAligned() failed", CrashLoopBackOff). Reported for Raspberry Pi OS; not confirmed either way for Ubuntu's `linux-raspi` | No Gateway: no Argo CD and Console UI by hostname. S3 on :9000 is not affected (its own LB Service, no Envoy) | Check in the P0 home dry run: `grep VA_BITS /boot/config-$(uname -r)` and `cilium-envoy` Running. Fallback 1: `envoy.enabled: false` (Envoy embedded in the agent pod; reported to work on a Pi 4). Fallback 2: disable `gatewayAPI` on this cluster, expose Argo CD with its own L2 LB Service and use `s3Service.exposeConsole` for the Console. Fallback 3: 48-bit VA kernel (only if Ubuntu ships one) |
| **MinIO on NFS.** MinIO does not support NFS for erasure-coded setups; single-drive mode tolerates it. NFS hiccups (NAS reboot, network) stall I/O (`hard` mount) | S3 errors or hangs during NAS outages. No erasure coding, so no bitrot healing | SNSD only, `hard` mounts (no silent corruption), RAID 1 on the NAS, HDD hibernation off, P7 NAS-reboot test |
| **Single 1 GbE NIC** carries S3 in and NFS out | Throughput about half of line rate | Accepted. Documented expectation (30-70 MB/s). Consumers should schedule big jobs at night |
| **DS213+ age.** DSM 6.2 is end of life (no security fixes since 2024-10-01). Disks are old and unknown | Vulnerable NAS; disk failure | Full wipe, SMART extended test before use, RAID 1, weekly SMART quick + monthly extended test with e-mail. NAS reachable only from the server subnet: no QuickConnect, no UPnP, no port forwards, DSM firewall allows NFS only from the Pi. Replace disks if any reallocated or pending sectors (DECIDE D12) |
| **AIStor Free terms.** Standalone only, no HA, no SLA/support. License expiry moves the server into restricted states. AIStor Free does not allow encryption at rest | No support; data unavailable if the license lapses | License in Infisical; renewal reminder from the expiry date shown in P6 (`mc license info`); encryption at rest out of scope |
| **USB SSD and bridge** (UAS quirks on some USB-SATA bridges) | I/O errors, boot problems | Use the blue USB 3 port and a known-good adapter or powered enclosure. If `dmesg` shows UAS resets, add `usb-storage.quirks=<vid>:<pid>:u` to `cmdline.txt` |
| **Single node** | Any Pi failure stops S3 at Steg | Accepted (secondary target). k3s state backup + Git make a rebuild a few hours |
| **Remote site** | No hands on site most of the time | Home dry run in P0, static IP, no dependency on Balzers for booting (NFS by IP, Cilium via loopback). Unattended upgrades with a reboot window (DECIDE D7) |
| **Inter-site link** | Consumers at Balzers cannot reach S3 when Site Magic is down | Accepted. Consumers retry; backups are not latency-critical |

---

## Open DECIDE items

Each one is resolved in the runbook step named and recorded here.

| ID | Question | Default | Step |
| --- | --- | --- | --- |
| D1 | Steg host IPs and VLAN: gateway, NAS and Pi IPs, LB pool, DHCP range. **Decided 2026-12-13:** subnet 10.97.10.0/24, gateway .1, NAS .2, Pi .101, LB pool .200-.220 (Gateway .200, S3 .201) | [Network](#network) table | P0.2 |
| D2 | Tailscale route to Steg. **Decided 2026-12-13:** Steg advertises 10.97.0.0/16 itself (own `tailscale-operator` on k3s-ste-1), so it works without Balzers. Branch `feat/tailscale-route-steg` is not merged (kept as is). Site Magic stays the primary site-to-site path | Decided | P0.7a, P7.9 |
| D3 | Admin user name on the Pi. **Decided 2026-12-13:** `niklas`, key-only SSH with the owner's ed25519 public key (in `user-data`) | Decided | P0.2 |
| D4 | NFS asynchronous writes on the DSM rule | Off (safer for S3 data; slower) | P2.8 |
| D5 | NFS version | 4.1 if offered, else 4.0, else 3 | P2.9 |
| D6 | Target of the k3s state backup | `s3.bal.949x.net`, dedicated bucket `k3s-ste-1-state-backup` and dedicated user (see [State backup protection](#state-backup-protection)) | P8.2 |
| D7 | Unattended-upgrades: security only, automatic reboot and its window | Security only, automatic reboot at 04:30 when a package needs it | P8.1 |
| D8 | Policy of the `GLOBAL_RW` user: built-in `readwrite`, or bucket-scoped from `misc/s3/custom-bucket-rw-policy.json` | Match whatever Balzers uses (check in P0.2) | P7.4 |
| D9 | Protection of the S3 data on the NAS: none (secondary target), bucket versioning, or Hyper Backup of the share to a USB disk | None | P8.4 |
| D10 | Console exposure if the Gateway + BackendTLSPolicy route fails | `s3Service.exposeConsole: true` (port 9443 on 10.97.10.201) | P7.6 |
| D11 | How the k3s-ste-1 values reach `main` (Argo CD tracks the default branch) | One PR with this branch, merged before P5 | P0.11 |
| D12 | Disk replacement threshold after SMART | Replace on any reallocated/pending sector or a failed extended test | P2.4 |

---

## Open verification items

All are "verify during build". The runbook step tagged OV-n resolves each one; write the answer here.

- **OV-1** Ubuntu 24.04 `linux-raspi` kernel VA bits, and whether `cilium-envoy` runs on the Pi 4 (P0.10, confirmed again in P4.3). _Answer: open._
- **OV-2** DSM version on the DS213+ (expected: 6.2.4 is the last) and the highest NFS version it offers (P2.2, P2.9). _Answer: open._
- **OV-3** Disk model, size and SMART state of both NAS disks (P2.3). _Answer: open._
- **OV-4** AIStor objects: the pool `labels` land on the MinIO pods; the console Service is `s3-console` (pinned with `objectStore.services.console.name`) and listens on port 9443; the auto-cert SANs include the name set in `consoleRoute.backendTLS.hostname` (P6.4). _Answer: open._
- **OV-5** MinIO serves the Let's Encrypt cert by SNI on :9000 while the operator auto-cert stays on (P7.2). _Answer: open._
- **OV-6** Cilium Gateway reaches the Console through the BackendTLSPolicy (P7.6). _Answer: open._
- **OV-7** The operator accepts the AIStor Free license from the `minio-license` Secret; license expiry date (P6.3). _Answer: open._
- **OV-8** Site Magic routes 10.97.10.0/24 (including the L2 LB IPs) to and from Balzers (P1.5, P7.1). _Answer: open._
- **OV-9** Cilium writes its CNI config to `/etc/cni/net.d/05-cilium.conflist` (the standard path k3s's containerd uses without flannel) and the node goes Ready (P4.3). _Answer: open._
- **OV-10** The consumer policy that Balzers' `GLOBAL_RW` user has (input for D8) (P0.2). _Answer: open._

---

## Out of scope

| Item | Note |
| --- | --- |
| Replication, mirroring, site replication between `s3.bal` and `s3.ste` | Owner decision: separate target, written directly |
| Changing consumers to write to `s3.ste` | Documented in [S3 conventions](#s3-conventions), done later per consumer |
| Monitoring (Prometheus, Loki, Alloy) on k3s-ste-1 | Later, for example Alloy remote-write to Balzers. Until then: Argo CD health and `mc admin info` |
| external-dns | Four static records |
| Velero on k3s-ste-1 | Nothing stateful besides MinIO data (on the NAS) and k3s state (own backup) |
| Encryption at rest (KMS/KES) | AIStor Free does not allow it |
| More nodes, HA | Single Pi by design |
| Workload apps (`app-settings` repo) | `projects.workloads.enabled: false` |
