# Site Steg: k3s-ste-1

**Status: operational (2026-12-16)**

Progress is tracked only in the runbook: [`k3s-ste-1-runbook.md`](k3s-ste-1-runbook.md). This plan is the reference (what and why). The short bootstrap order is in [`clusters/k3s-ste-1/README.md`](../../clusters/k3s-ste-1/README.md).

Goal: a second site, Steg ("ste"), with its own small Kubernetes cluster `k3s-ste-1`. Its only real job is a **second, independent S3 target**: MinIO AIStor at `https://s3.ste.949x.net:9000` (region `ste`), with data on a Synology NAS at Steg. Consumers at Balzers write to it directly, as a separate target. There is no replication or mirroring from `s3.bal.949x.net`.

---

## Contents

1. [Decisions](#decisions)
2. [Hardware](#hardware)
3. [Architecture](#architecture)
4. [Network](#network)
5. [k3s](#k3s)
6. [Cilium](#cilium)
7. [Storage](#storage)
8. [S3 (AIStor)](#s3-aistor)
9. [S3 conventions](#s3-conventions)
10. [GitOps and secrets](#gitops-and-secrets)
11. [Backups](#backups)
12. [Risks](#risks)
13. [Open DECIDE items](#open-decide-items)
14. [Open verification items](#open-verification-items)
15. [Out of scope](#out-of-scope)

---

## Decisions

Owner decisions are final. Rows marked **DECIDE** are defaults that the owner can still change (see [Open DECIDE items](#open-decide-items)).

| Area | Choice | Why |
| --- | --- | --- |
| Hardware | Old **MacBook Pro 15" 2017** (MacBookPro14,3), 16 GB, internal 500 GB NVMe, USB-C Ethernet dock (decided 2026-12-14, see [Hardware](#hardware)) | Owner decision. Replaces the first-choice hardware, which failed on 2026-12-13 (runbook session log). Already owned, amd64, twice the RAM, internal NVMe instead of a USB disk, and the battery acts as a small UPS |
| NAS | Synology DS213+, 2 disks (WD Red WD30EFRX, 3 TB CMR each, 2.7 TB usable in RAID 1), fully wiped | Owner decision. Holds the S3 data over NFS |
| OS | **Ubuntu Server 26.04.x LTS amd64**, standard installer from a USB stick, macOS wiped (decided 2026-12-14) | User preference, current LTS. 26.04.1 ships kernel 7.0 and is supported until 2031. cgroup v2 with the memory controller is the default, no kernel cmdline changes. 24.04 stays the fallback if the dry run fails |
| Host setup | Installer (user, host name, SSH key, entire disk with LVM, root LV 100G), then the idempotent [`bootstrap-host.sh`](../../clusters/k3s-ste-1/scripts/bootstrap-host.sh) and a netplan file from [`clusters/k3s-ste-1/netplan/`](../../clusters/k3s-ste-1/netplan/) | Reproducible: packages, sysctl, key-only SSH, lid, sleep, fan and battery handling, swap and Wi-Fi off. No apt before NTP sync, apt timers paused during the upgrade (lesson from the first attempt) |
| NIC | USB-C Ethernet dock, renamed to **`lan0`** by netplan (match by kernel driver `r8152`/`r8153_ecm`/`ax88179_178a`, not by name; dock-independent within those chips) | Stable name for Cilium `devices` and the L2 policy from the first boot on. Wi-Fi (BCM43602) disabled |
| Power | NVRAM `AutoBoot=%03` (set on macOS before the wipe): powers on when AC returns. upower powers off cleanly at 10 % battery | No BMC/IPMI. Battery as a mini UPS bridges short outages |
| Distro | k3s **v1.36.7+k3s1**, single server, default SQLite datastore | One node, so no etcd. 1.36 is the newest Kubernetes minor that Cilium 1.20 is tested with (1.33-1.36). k3s 1.37.3 exists but is untested with Cilium 1.20 |
| CNI | Cilium **1.20.5** (same chart as the other clusters): kube-proxy replacement, Gateway API, LB IPAM, **L2 announcements** | Owner wants Cilium and Gateway API. There is no BGP router at Steg, so LB IPs are announced by ARP (CiliumL2AnnouncementPolicy) |
| CIDRs | Pod **10.31.0.0/16**, service **10.32.0.0/16** | No overlap with omni-local (10.11/10.12), zendo (10.111/16, 10.112/12), k3s-bal-1 (10.21/10.22), spark (RKE2 defaults 10.42/10.43), Balzers LAN 10.96/16 or Steg LAN 10.97/16 |
| S3 software | MinIO **AIStor**, `aistor-operator` 6.3.1 + `aistor-objectstore` 1.2.0 from `https://helm.min.io/` | Same product as `s3.bal.949x.net`. amd64 images, like Balzers |
| S3 license | AIStor **Free** (single node), license JWT in Infisical | Owner decision. Free covers standalone (single-node) deployments only |
| S3 layout | Single node, single drive (SNSD) on one NFS volume | MinIO tolerates NFS only in single-drive mode. One NAS volume, so one drive |
| S3 exposure | Own LoadBalancer Service on **10.97.10.201:9000**, TLS terminated by MinIO itself with a Let's Encrypt cert (cert-manager, DNS-01) | Large uploads go straight to MinIO, without Envoy in the path. Same URL shape as Balzers (`s3.bal.949x.net:9000`) |
| UIs | Argo CD and the AIStor Console via the Cilium Gateway (**10.97.10.200**) and a `*.ste.949x.net` wildcard cert | Same pattern as the other clusters' internal gateways |
| NFS | csi-driver-nfs 4.13.6, StorageClasses `nfs-csi-retain` / `nfs-csi-delete`, server by **IP** | Same chart and class names as the other clusters. IP, not name, so storage does not depend on DNS at all |
| DNS | UniFi local DNS records (Settings > Policy Table > DNS records) with private IPs, created by hand. No external-dns | Four static records, resolved locally by the UniFi gateway (10.97.10.1, the DHCP-provided resolver), so no dependency on Cloudflare or the internet link. Cloudflare stays only for cert-manager DNS-01 |
| Certificates | cert-manager with the existing global `letsencrypt-prod` ClusterIssuer (Cloudflare DNS-01) | Already in `global-cert-manager-helm-values.yaml` |
| GitOps | Own Argo CD on the node, instance key `k3s-ste-1`, app-of-apps like the other clusters | Independent site: no cross-site dependency on Balzers' Argo CD |
| Secrets | External Secrets + Infisical, **new machine identity** for k3s-ste-1 | Can be revoked on its own. Keys follow the repo convention (`K3S_STE_1_` = this cluster only, `GLOBAL_` = shared by consumers) |
| Network layout | Server subnet **10.97.10.0/24** (owner confirmed). Host IPs: decided (D1, 2026-12-13), table below | Subnet and gateway, NAS, node and LB IPs are decided |
| Inter-site | UniFi Site Magic (mesh) between Balzers and Steg | Owner decision. Site-to-site path. Tailscale reaches Steg directly through k3s-ste-1's own subnet router (observed primary); the Balzers Connectors could be failover if the owner approves the route, see D2 |

---

## Hardware

Decided 2026-12-14. It replaces the first-choice hardware, which failed on 2026-12-13 (runbook session log).

| Item | Value | Notes |
| --- | --- | --- |
| Machine | MacBook Pro 15" 2017, model `MacBookPro14,3` | macOS wiped, Ubuntu only |
| CPU | Intel Core i7-7820HQ, 4 cores / 8 threads, amd64 | |
| RAM | 16 GB | See the resource budget under [Architecture](#architecture) |
| Disk | Apple NVMe, 500 GB, internal | Entire disk with **LVM** (no encryption, a LUKS passphrase would block unattended reboots): `/boot/efi` about 1G, `/boot` about 2G, VG `ubuntu-vg` with root LV `ubuntu-lv` **100G** (ext4, `/`; covers the OS, k3s and containerd images under `/var/lib/rancher/k3s`, and logs). The remaining ~360 GB of the VG stay unallocated, reserved for **TopoLVM** (a future option, not deployed now; see DECIDE D13), for example local AIStor data on a TopoLVM volume as an alternative to NFS. A plain ext4 root could not be converted later without repartitioning offline. The installer's `/swap.img` is removed by `bootstrap-host.sh` |
| Security chip | Apple T1 (not T2) | Boots Linux from USB with Option held at power-on, no Startup Security Utility changes needed |
| NIC | USB-C Ethernet dock (model noted in P0.9; usually Realtek r8152 or ASIX AX88179) | Kernel name `enx<mac>`, renamed to `lan0` by netplan, matched by `driver:` (the in-use OWC dock is RTL8153, `r8152`). Not by name: a `name: "enx*"` match plus `set-name` stops matching after the rename, so a udev re-trigger during an upgrade renames the NIC back and drops its IP (seen 2026-12-14). A replacement dock with a listed driver needs no netplan edit, as long as it is the only USB NIC; another driver needs a one-line netplan edit (runbook Day 2) |
| Wi-Fi | Broadcom BCM43602 (`brcmfmac`) | Not used: blacklisted by `bootstrap-host.sh` |
| Keyboard, Touch Bar | Internal keyboard/trackpad need the mainline `applespi` driver, which may not load in the installer; the Touch Bar (Esc, F-keys) has no driver | Keep a USB keyboard (and a USB-C hub or adapter for it and the stick) at hand for the install and console work. A server does not need the Touch Bar |
| Ports | 4x Thunderbolt 3 / USB-C only | One for the Ethernet adapter, one for the charger (87 W USB-C). The OWC dock needs its own power and loses it on every mains outage whatever the charger layout; recovery is unattended (watchdog, Risks, D14) |
| Fans, sensors | `applesmc` + `coretemp`, `mbpfan` daemon | The SMC runs the fans on its own as well; `mbpfan` ramps earlier |
| Power | Battery as a mini UPS; NVRAM `AutoBoot=%03` powers on when AC is connected; upower powers off at 10 % | Set on macOS before the wipe (runbook P0.9); NVRAM survives the OS wipe |
| Console | Built-in display; login with the installer password, USB keyboard | Recovery path when the network config is broken (no disk removal needed) |

**Open option, not a change: AIStor on the internal NVMe.** MinIO prefers local drives, and the 500 GB NVMe would be faster than NFS to the DS213+. The decision stays NFS on the NAS: more capacity (about 2.7 TB vs. roughly 400 GB free) and RAID 1 redundancy, while the laptop's single disk has none. Revisit only if NFS performance or stability is not good enough (P3.3, P7.5, P7.7).

---

## Architecture

```text
 Balzers (10.96.0.0/16)                       Steg (10.97.0.0/16)
 ----------------------                       ----------------------------------------------
 consumers (k3s-bal-1, zendo,     UniFi        MacBook Pro "k3s-ste-1" 10.97.10.101 (lan0, USB 1 GbE)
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
                                              Synology DS213+ 10.97.10.3  <------+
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
| tailscale-operator | tailscale-operator | Own operator and Connector `k3s-ste-1-local-networks-subnet-router` advertising 10.97.0.0/16, observed as the primary router for it (D2). OAuth client from Infisical `/tailscale/K3S_STE_1_TS_OPERATOR_CLIENT_*` |

Resource budget: every new workload has a memory limit. Rough steady state is about 3 GB of the 16 GB: k3s about 600 MB, Cilium agent + Envoy + operator about 700 MB, Argo CD about 1 GB, MinIO 0.5-2 GB, the rest is small. The limits, the kubelet reservations and the MinIO 2 Gi limit were sized for the original 8 GB node. They could be relaxed on 16 GB (for example MinIO 4 Gi); not changed for now, revisit after P7 with real usage.

---

## Network

The server subnet **10.97.10.0/24** and the host IPs in it (gateway .1, NAS .3, node .101, LB pool .200-.220 with Gateway .200 and S3 .201) are **decided** (D1, 2026-12-13). This table is the single source: if a host IP changes, edit it here first, then every file that repeats the IP (`grep -rn "10.97.10" apps clusters`), then the DNS records.

| Item | Value | Where it is used |
| --- | --- | --- |
| Steg supernet | 10.97.0.0/16 | UniFi; Tailscale subnet routers: k3s-ste-1 (observed primary); Balzers Connectors only if 10.97.0.0/16 is approved for them (optional) |
| Server subnet | **10.97.10.0/24** (decided) | UniFi network (VLAN DECIDE) |
| Gateway / resolver | **10.97.10.1** | `clusters/k3s-ste-1/netplan/50-k3s-ste-1.yaml` |
| NAS | **10.97.10.3** (`nas.ste.949x.net`) | DSM static IP or DHCP reservation; `apps/csi-driver-nfs/settings/k3s-ste-1/` |
| Node k3s-ste-1 | **10.97.10.101** (`k3s-ste-1.ste.949x.net`) on `lan0` | `netplan/50-k3s-ste-1.yaml`; DSM NFS rule |
| Cilium LB pool | **10.97.10.200-10.97.10.220** | `apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-config-helm-values.yaml`. Must be outside the DHCP range |
| Internal gateway | **10.97.10.200** | same file |
| S3 | **10.97.10.201** | `apps/aistor/settings/k3s-ste-1/k3s-ste-1-aistor-config-helm-values.yaml` |
| DHCP range | anything that excludes .1-.20, .100-.120 and .200-.220 | UniFi |

### DNS (UniFi local DNS records, user step)

| Record | Type | Value |
| --- | --- | --- |
| `*.ste.949x.net` | A | 10.97.10.200 |
| `s3.ste.949x.net` | A | 10.97.10.201 |
| `nas.ste.949x.net` | A | 10.97.10.3 |
| `k3s-ste-1.ste.949x.net` | A | 10.97.10.101 |

The specific records win over the wildcard. `argocd.ste.949x.net` and `s3-console.ste.949x.net` use the wildcard. If UniFi does not accept a wildcard, add per-host records for `argocd.ste.949x.net` and `s3-console.ste.949x.net` pointing to 10.97.10.200.

**No DNS search domain on the node.** The netplan files set no `search: [ste.949x.net]` on purpose (the DHCP variant also ignores DHCP domains). Pods use `ndots:5` and inherit the node's search list, so `github.com` would first be tried as `github.com.ste.949x.net`, which the wildcard answers with 10.97.10.200. Every external name (GitHub, `eu.infisical.com`, ACME) would then resolve to the gateway. Runbook P3.2 (host) and P4.3 (pod) check that `github.com` resolves to a public IP.

**systemd-networkd leaves Cilium alone.** `bootstrap-host.sh` writes `/etc/systemd/networkd.conf.d/90-cilium.conf` with `ManageForeignRoutingPolicyRules=no` and `ManageForeignRoutes=no`: otherwise a networkd restart (for example during unattended upgrades) deletes Cilium's routes and ip rules.

### Inter-site routing

UniFi Site Magic routes 10.96.0.0/16 and 10.97.0.0/16 between the sites. The UniFi zone-based firewall still applies on both consoles: the Steg Server network (10.97.10.0/24) is its own isolated zone "Server", so only the node IP 10.97.10.101 is allowed to the Balzers NAS 10.96.10.2 (TCP 9000 and ICMP, policies created 2026-12-15, runbook P1.4). Steg servers have no access to Balzers Internal. L2-announced LB IPs are ordinary addresses in 10.97.10.0/24: the Steg gateway ARPs for them and the node answers on `lan0`, so they are reachable from Balzers like any host. Runbook P1 checks both directions; P7 checks the LB IPs.

Tailscale (D2, decided 2026-12-13, **corrected 2026-12-16**): k3s-ste-1 runs its own `tailscale-operator` with a Connector `k3s-ste-1-local-networks-subnet-router` that advertises 10.97.0.0/16. omni-local and zendo (Balzers, on main) also advertise the prefix in their values files (`apps/tailscale-operator/settings/{omni-local,zendo}/*-config-helm-values.yaml`), but the P7 check showed that the **k3s-ste-1 Connector is the primary router for 10.97.0.0/16**: omni-local's primary routes are only 10.96.10/30/210/211.0/24 and zendo has none, so 10.97.0.0/16 was most likely never approved for the Balzers Connectors. Traffic flows laptop to Tailscale to k3s-ste-1 directly, as originally planned. The Balzers routers would act as failover only if the owner approves 10.97.0.0/16 for them in the Tailscale admin console; that is optional and not decided yet. Tailscale uses one primary router per prefix. The planned k3s-bal-1 (branch `migration/k3s-bal-1`, separate, out of scope here) would add another router for the prefix.  Branch `feat/tailscale-route-steg` (ad6cb09, routes 10.97.0.0/16 via the Balzers clusters) is **not** to be merged and is left untouched. OAuth client: scopes Devices Core, Auth Keys and Services (write), tag `tag:k8s-operator`; keys `/tailscale/K3S_STE_1_TS_OPERATOR_CLIENT_ID` and `_CLIENT_SECRET` in Infisical (runbook P0.7a). The route is approved by `autoApprovers` (`"10.97.0.0/16": ["tag:k8s"]` under `routes`) or by hand in the admin console after P6.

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
| Node IP | Not set: k3s uses the address of the default-route interface (`lan0`), so the same config works on DHCP in the dry run and on 10.97.10.101 at Steg. No `flannel-iface` (flannel is off) |
| Install | `scripts/install-k3s.sh` on the node, after `bootstrap-host.sh`: prerequisite checks (cgroup v2 + memory controller, swap off, `lan0`, networkd drop-in, NFS client, vxlan and wireguard modules), then `get.k3s.io` with `INSTALL_K3S_VERSION` |
| Upgrades | Manual: bump the pin (Renovate PR, automerge off in `renovate.json`), re-run the install script. No system-upgrade-controller for one node |

---

## Cilium

Values: global `apps/cilium/settings/global-cilium-helm-values.yaml` + [`k3s-ste-1-cilium-helm-values.yaml`](../../apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-helm-values.yaml). Config chart values: [`k3s-ste-1-cilium-config-helm-values.yaml`](../../apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-config-helm-values.yaml).

| Setting | Value | Why |
| --- | --- | --- |
| `k8sServiceHost` / `k8sServicePort` | `127.0.0.1` / `6443` | Agent and operator run in the host network on the only server, so loopback reaches the API with no dependency on the node IP or DNS (the IP differs between the dry run and Steg). Must change if a second node ever joins |
| `kubeProxyReplacement` | `true` (global) | k3s runs without kube-proxy |
| `bgpControlPlane.enabled` | `false` | No BGP at Steg |
| `l2announcements.enabled` | `true` | ARP for LB IPs |
| `k8sClientRateLimit` | qps 20 / burst 40 | Cilium docs: L2 leases need more API budget than the default 10/20 |
| `devices` | `lan0` | L2 announcements only work on listed devices. `lan0` is the USB NIC, renamed by netplan |
| `cgroup` | `autoMount: true`, `hostRoot: /run/cilium/cgroupv2` (chart defaults) | The global values are the Talos variant |
| `cni.binPath` / `cni.confPath` | chart defaults `/opt/cni/bin` / `/etc/cni/net.d` (not set) | With `flannel-backend: none`, k3s does not set its own CNI dirs, so its containerd uses the standard ones |
| Capabilities | chart defaults (adds `SYS_MODULE`, `SYSLOG` back) | The global list is cut down for Talos |
| `operator.replicas` | 1 | One node |
| WireGuard, Hubble relay, Gateway API | from global values | Unchanged |
| Memory limits | agent 1 Gi, Envoy 512 Mi, operator 256 Mi, Hubble relay 128 Mi | Repo style, sized for 8 GB; could be relaxed on 16 GB (not changed) |

cilium-config chart (changed for this site, existing clusters render unchanged):

- New value `bgp.enabled` (default `true`). The three BGP templates only render when it is true. k3s-ste-1 sets it to `false`.
- New template `l2-announcement-policy.yaml`, off by default (`l2Announcement.enabled: false`). k3s-ste-1 enables it on `^lan0$` for every Service with a `cilium-lb-ip-pool` label.
- One pool `internal-lb-ip-pool` 10.97.10.200-220 and the `internal-gateway` on 10.97.10.200 with `*.ste.949x.net`. No external gateway.

---

## Storage

| Item | Choice |
| --- | --- |
| NAS | Synology DS213+ (2013, Freescale QorIQ PowerPC, 512 MB RAM) |
| DSM | **6.2.x is the last release for the DS213+** (no DSM 7). DSM 6.2 reached end of extended life on 2024-10-01: no more security updates. See [Risks](#risks) |
| Wipe | Full wipe: DSM "Erase all data" reset, then fresh DSM 6.2.4 install (runbook P2). A Mode 2 hardware reset only reinstalls DSM and keeps the data, so it is the fallback path, followed by deleting the pool |
| Disks | 2 disks, WD Red WD30EFRX, 3 TB CMR each (verified 2026-12-16: 2.7 TB usable in RAID 1). SMART extended test before use |
| Pool / volume | RAID 1 (SHR with 2 equal disks is the same), one volume `volume1`, **ext4** (the DS213+ cannot use Btrfs), **2.7 TB usable** (recorded 2026-12-16) |
| Share | `k8s-csi-driver-nfs`, sub-folder `k3s-ste-1` (created in File Station). Recycle bin off |
| Synology ACL | DSM shared folders use Synology ACLs. A uid without a DSM user (uid 1000) got EACCES even with POSIX 2775. Fix: shared-folder permission **"Everyone: Allow Read & Write"**, applied to the folder, sub-folders and files (File Station > Properties > Permission). Access control is then the NFS rule (host 10.97.10.101 only); keep SMB access to this share off |
| NFS rule | Host 10.97.10.101 only, read/write, squash **No mapping**, security `sys`, asynchronous **off** (DECIDE D4), "Allow users to access mounted subfolders" **on** |
| NFS version | **NFSv3** (re-decided 2026-12-16, D5). DSM 6.2.4 offers up to v4.0, but v4.0 uses name-based idmapping (all files 65534/nobody, chown EINVAL, uid 1000 has no DSM user). v3 uses numeric uids; locks work through NLM (rpc-statd starts on demand from nfs-common). Mount options: `nfsvers=3,hard,noatime,nodiratime,rsize=131072,wsize=131072` (server caps at 131072; no `nolock`) |
| Squash choice | "No mapping" (no root squash): the CSI driver creates per-PVC sub-directories as root, and the kubelet sets group ownership for the MinIO pod (`fsGroup: 1000`). Root squash or "map all users" breaks both. The rule is limited to the node's IP |
| HDD hibernation | Off. MinIO touches the drive constantly; spin-up delays cause S3 timeouts |
| StorageClasses | `nfs-csi-retain` (MinIO data), `nfs-csi-delete`. No default class |
| Snapshots | Not available: DSM snapshots need Btrfs. See DECIDE D9 |

---

## S3 (AIStor)

| Item | Value |
| --- | --- |
| Charts | `aistor-operator` 6.3.1 (app `v20261113230251.0.0`), `aistor-objectstore` 1.2.0 ([index](https://helm.min.io/index.yaml), checked 2026-12-13). Renovate never automerges AIStor charts or images (remote site, auto-synced) |
| Namespaces | `aistor-operator`, `aistor-objectstore` |
| ObjectStore | `s3`, pool `pool-0`: `servers: 1`, `volumesPerServer: 1`, PVC `nfs-csi-retain`, size 2400Gi (NFS does not enforce it; set below the measured 2.7 TB usable), `pvcProtection: true` |
| Pod | 250m / 512Mi requested, 2 Gi memory limit, runs as UID/GID 1000, `fsGroupChangePolicy: OnRootMismatch` |
| License | Secret `minio-license` (key `minio.license`) in `aistor-operator`, from Infisical `/minio-aistor-s3-ste/K3S_STE_1_AISTOR_LICENSE`. The operator picks it up automatically |
| Root credentials | Secret `aistor-root-config` (key `config.env`, `export MINIO_ROOT_USER/PASSWORD`), from `/minio-aistor-s3-ste/K3S_STE_1_ROOT_USER` and `K3S_STE_1_ROOT_PASSWORD`. Chart setting `secrets.existingSecret: true`, so no secret is in git |
| TLS | Operator auto-cert stays on (cluster CA, in-cluster names). The Let's Encrypt cert `s3-ste-949x-net-tls` (cert-manager Certificate, DNS-01) is added as an extra server cert, and MinIO selects it by SNI for `s3.ste.949x.net`. AIStor reloads changed certs without restart |
| Region | `MINIO_SITE_REGION=ste` |
| S3 endpoint | `https://s3.ste.949x.net:9000`: LoadBalancer Service `s3-ste`, L2 IP 10.97.10.201, port 9000 to pod port 9000, selected by the pool label `homelab.949x.net/s3-endpoint: s3-ste` |
| Console | `https://s3-console.ste.949x.net`: HTTPRoute on the internal gateway to the operator's console Service, name pinned to `s3-console` with `objectStore.services.console.name` (port 9443, TLS). A BackendTLSPolicy makes Envoy use TLS to the backend and trust the cluster CA (ConfigMap `kube-root-ca.crt`). Fallback: `s3Service.exposeConsole: true` puts 9443 on the S3 IP (MinIO serves the LE cert there too), or port-forward |
| Users | Root only for admin. One read/write user (`GLOBAL_RW_*`) for consumers, created with `mc admin user add` in P7 (D8 decided 2026-12-16: built-in `readwrite`, created manually) |
| Not used | Site/bucket replication, mirroring, KMS/encryption at rest, SFTP, Prometheus scraping |

---

## S3 conventions

Documented here for consumers. First consumers: Velero on `zendo` and `omni-local`, which use Steg as a second destination next to Balzers (buckets `zendo-velero-offsite` and `omni-local-velero-offsite`). These buckets are created by hand and must exist before that change is merged, because Argo CD syncs it automatically.

| Item | Convention |
| --- | --- |
| Endpoint | `https://s3.ste.949x.net:9000` (public CA, no custom CA bundle needed) |
| Region | `ste` |
| Addressing | Path-style (`s3ForcePathStyle: true`, `bucket-lookup-type: path`, `force_path_style`). No bucket DNS |
| Bucket names | `<consumer>-<purpose>`, the same scheme as Balzers. Examples: `zendo-velero-offsite`, `omni-local-velero-offsite`, `k3s-bal-1-etcd-snapshots-ste`, `k3s-ste-1-smoke-test` |
| Credentials | Infisical `/minio-aistor-s3-ste/GLOBAL_RW_ACCESS_KEY` and `/minio-aistor-s3-ste/GLOBAL_RW_SECRET_KEY` (same key names as `/minio-aistor-s3-bal/`, so a consumer switches by path) |
| Admin only | `/minio-aistor-s3-ste/K3S_STE_1_ROOT_USER`, `K3S_STE_1_ROOT_PASSWORD`, `K3S_STE_1_AISTOR_LICENSE` |
| Lifecycle | Per bucket with `mc ilm rule import ste/<bucket> < misc/s3/30d-retention-policy.json` (or `60d-...`), as at Balzers |
| Bucket creation | By hand with `mc mb` (no IaC for buckets, same as Balzers) |

How a consumer points at it, for example a second Velero BackupStorageLocation (as in `apps/velero/settings/zendo/zendo-velero-helm-values.yaml`):

```yaml
- name: minio-aistor-s3-ste
  provider: aws
  bucket: <consumer>-velero-offsite
  credential:
    name: velero-s3-ste-keys
    key: cloud
  config:
    s3Url: https://s3.ste.949x.net:9000
    publicUrl: https://s3.ste.949x.net:9000
    region: ste
    s3ForcePathStyle: true
```

with an ExternalSecret (`velero-s3-ste-keys`) that reads `/minio-aistor-s3-ste/GLOBAL_RW_ACCESS_KEY` / `GLOBAL_RW_SECRET_KEY`. Loki, Thanos and Tempo take `endpoint: s3.ste.949x.net:9000`, `region: ste`, path-style, `insecure: false`.

Throughput expectation: about 30-70 MB/s for large objects. Each byte crosses the node's single USB 1 GbE adapter twice (in from the client, out to the NAS), and the DS213+ writes RAID 1 on ext4 with a 1 GHz PowerPC CPU. Fine for backups and offsite copies; not for hot data.

---

## GitOps and secrets

| Item | Value |
| --- | --- |
| Argo CD | Own instance on the node. `apps/argocd/settings/k3s-ste-1/`: `argocd.ste.949x.net`, no ServiceMonitors |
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
| k3s state (SQLite, token, TLS, encryption config, node password) | `clusters/k3s-ste-1/scripts/k3s-state-backup.sh`, daily systemd timer, `sqlite3 .backup` (online), **encrypted with `age`** before upload | **DECIDE D6**, default `s3.bal.949x.net` bucket `k3s-ste-1-state-backup` (offsite from the node and NAS), written by a dedicated S3 user |
| S3 data at Steg | None. This S3 is itself a secondary target for data whose primary copy lives at Balzers | DECIDE D9 if that changes |
| NAS config | DSM configuration backup file (`.dss`) after P2 | Laptop / Infisical attachment |

Restore of k3s state: before (re)installing k3s, decrypt the archive with the offline `age` key and untar it with `-C /var/lib/rancher/k3s` (it contains `server/...`) plus the node password to `/etc/rancher/node/password`, then run the install script (runbook "Day 2").

### State backup protection

The archive holds the cluster CA keys, the join token and the secrets-encryption key: anyone with it can decrypt every Secret in the datastore and mint cluster-admin credentials. So:

| Item | Choice |
| --- | --- |
| Encryption | `age`, to one recipient. The **public** key is `AGE_RECIPIENT` in `/etc/k3s-state-backup.env` on the node and recorded here (generated by the user, P0.7b, 2026-12-16): `age1pq1g45cyef9f38n3nrk6jzznq4a4ufct4gzwqpnx9tmmpwsksssc0r9qc5zgklyxcxptfldgzelzt9qkv7negcdwlndgat35dpmlucmjf5gjzrfkmvshz3m6vwx5jn5p36pphxkdqa3j7tm5qgfwp23hfleyvzachc6uxajhz9505ygg0rvkkj25hr36nx6c5narkvzwvp8r03yw9lf99gjlryaf2uj630h06yggyl78yu0pkzs00f2ujvs0e7yj2cthynmlk7wdtmy0f9mje5rs9r86eqk0py0ylxzshg9pdk7090979hdemqlafvxen6pq9539pv9y7t7pu5we4vxfp4q9we4c2gjyxm82cnvwst43jyccg8kvjs9hp4gs3zw59fgwerxqfc6eddtc5lpeqsq4wahl39xz20rk265vjkc92cues2snesztrcyqtwuczvfdzmtuyqrmxzpc9ck57ea6t879s94hp3nclhzw9uh2drdsff86sa97n65pqdz4g2jhp9xuqrgayz9kptpc4xvhjm88ss96mqdzaus6hs8vwcxxgktyp7urj224kvtyjvnmtdkd6tyg6kpz6p2y32wvtqkfhfehyv4vel6jc2x53p8s4q83eykxjuyf9g0uqmnvsqrt46pgpv5ssu528wgualu57vva0p2ej643e2ezlmz00y2t6q0fke89ua4sjmuhxexj3whecqegknfasv9r24y9yq0wa49ekd8c7pgg78rfnxfzpyty5xqwan7l7x8e54rz025h3fw0dk5vpp6mryenz9vd5elvu9yc6asrfrfrwffqykgcng2qvcsr9caj76362zclt599yy7885uuu455ecsmpx9dd92jqamd3lss95wsxfjk2d6yxsqqt8v5jafh3v9w7u79nxzgv2c9rme9g0u3vu03ejpm3vqwzjkkxkz90z7574ktnxq40pyatfx5xscvqksqhq3vcj66dw2xrp2jnpkyy424f6fj7pxzzafsvj6vduwv3wzclpzs667kzp5hh7swfzpegkus5sca4v3zddseu4ve56l33gq26f09qjuxwy3t4yq5dg5k00p3vczw0xqv4ty56hg54ulvvrqayu29gdxlkyj3adhkpqsng0zpf5x3q3a3exzdz85t9qs5wujxjlraqj2vfq5thjmkt4u2kmxyk6e9qvhas33x0c8evza3w8hxxqj3yuwyxj3e225q7j2wznsdslpvsjff0nc83k5jq46gkszh970xj6nulnuer2h492l2qrufzj4f7qef2rkm0rh2kvk9d55pdy7qu5vvp2ev88ep3zhsz54zvw3udg5ngek32wtnhhdq8eug49e33elvcntgqfj58ycc33yuzu50ecse9df69de37et5fq3djrhhyx83aky7zvq5mjzc0zr3fhfldmrsaw9ckrcpg32y49njgnpe7x8d75zxt23hwx0gtcvhqq252exfxwglqwker832lz70szc4w3skxehjwttnwvyv3025yaz49sf3adtan7v3p6aww6du2y4wdggfr523eg5fc7cep0huqk94s7yhwrtlt4nff24yheh09xg0js5c0phmrrst3m49stm7y74t2zu57zfz4082u8c5qdyqp60szqxwhe3v8lsepcysz6stfs2q5zh4nvtrujt86xjq79saqfkxcpqw2y39uapsc6retftjmydaqdq6lmqlg6s3hjjnvhk2fk9hjf8p2xyj7cnpcertn8m6wkup7u8gfjeyafyfgqger2zjutfdcetjpcyylnh9maw4va8ns97elrqp2ppyjwh0mupvz3ttyak60xqmx6x4rrdmja7wnhgc8pmdpzuvncmzwzw648267sdxcspa8hj4dw58wclh3kn9r64mgqp3sqppv2kcv8v9y3y74ch3uag4km72gp7xc9v` (post-quantum hybrid, ML-KEM; **needs age >= 1.3**, Ubuntu 26.04's `age` 1.2.1 cannot use it, see the age binary row). The script refuses to upload without it |
| age binary | Decided 2026-12-16 (option B: keep the PQ recipient instead of a classic X25519 one): the node runs the upstream release from GitHub (FiloSottile/age), not the apt package. [`bootstrap-host.sh`](../../clusters/k3s-ste-1/scripts/bootstrap-host.sh) purges apt `age` and installs `age` and `age-keygen` to `/usr/local/bin` (first in the systemd `PATH`), pinned by `AGE_VERSION` (v1.4.0) and `AGE_SHA256_AMD64` (SHA-256 of the linux-amd64 tarball, matches the GitHub release asset digest). Renovate bumps `AGE_VERSION` without automerge; the checksum is updated by hand in the same PR, otherwise the script stops with a checksum mismatch. The laptop needs age >= 1.3 too, for decryption |
| Private key | Generated on the laptop with `age-keygen` (P8.2), never on the node, never in the repo. Kept in the password manager (item "k3s-ste-1 state backup age key") and in Infisical project `k3s-ste-1-offline` (env `prod`, folder `/`, key `K3S_STE_1_STATE_BACKUP_AGE_KEY`), a separate project that **no machine identity can read** (accepted by the owner 2026-12-13; created by the user in runbook P0.7b) (the cluster identities read all of `homelab`/`prod`, so it must not go there) |
| S3 user | Dedicated user `k3s-ste-1-state-backup` on `s3.bal`, not the shared `GLOBAL_RW` key. Policy [`misc/s3/k3s-ste-1-state-backup-policy.json`](../../misc/s3/k3s-ste-1-state-backup-policy.json): list/get/put on bucket `k3s-ste-1-state-backup` only, no delete (old backups expire by lifecycle, not by the node). Keys in Infisical `/minio-aistor-s3-bal/K3S_STE_1_STATE_BACKUP_ACCESS_KEY` / `K3S_STE_1_STATE_BACKUP_SECRET_KEY` |
| Bucket | Dedicated `k3s-ste-1-state-backup`, lifecycle `misc/s3/60d-retention-policy.json` |

---

## Risks

| Risk | Impact | Mitigation |
| --- | --- | --- |
| **Tailscale primary route is k3s-ste-1.** Observed 2026-12-16: the k3s-ste-1 Connector is the primary router for 10.97.0.0/16; the Balzers Connectors advertise it but most likely were never approved for it | Tailscale access to Steg depends on the k3s-ste-1 node and Steg internet. There is no failover unless the owner approves 10.97.0.0/16 for the Balzers Connectors | Accepted. Optional: approve the prefix for omni-local/zendo in the Tailscale admin console (not decided). P7.9 tests the failover only in that case. Only one router is primary per prefix |
| **Old laptop battery, plugged in 24/7.** Lithium cells kept at 100 % and warm age fast and can swell. Linux has no charge limit for this model (no `charge_control_end_threshold` via `applesmc`) | Swollen battery: deformed case, trackpad pressure, fire risk in the worst case; the mini UPS shrinks | Battery health at the start (2026-12-14, P0.14): 347 cycles, capacity 87.4 % of design. Check every few months: `upower -i $(upower -e \| grep BAT)` (capacity, energy-full vs. energy-full-design), `cat /sys/class/power_supply/BAT0/cycle_count`, and a look at the case (lid not closing flat, trackpad raised, bottom bulging). Swollen: power off, remove or replace the battery; the node then runs without the UPS function |
| **MinIO on NFS.** MinIO does not support NFS for erasure-coded setups; single-drive mode tolerates it. NFS hiccups (NAS reboot, network) stall I/O (`hard` mount) | S3 errors or hangs during NAS outages. No erasure coding, so no bitrot healing | SNSD only, `hard` mounts (no silent corruption), RAID 1 on the NAS, HDD hibernation off, P7 NAS-reboot test. A `hard` NFS mount can block a clean shutdown when the NIC is gone (dock power loss), so `lan0-watchdog` escalates: if the host is still up 5 min after `systemctl reboot`, it runs `systemctl reboot --force`, then `--force --force` (state in `/run/lan0-watchdog.requested`); systemd's own reboot timeout (`reboot.target` `JobTimeoutSec=30min`, reboot-force) is the last resort. Tested in P7.7 with MinIO running. Open option: AIStor on the internal NVMe (see [Hardware](#hardware)) |
| **Single USB NIC** (USB-C Ethernet adapter, 1 GbE) carries S3 in and NFS out, and is the only network path | Throughput about half of line rate. Adapter failure, a loose plug or a USB reset takes the node off the network; a second USB NIC with a listed driver would make the `driver:` match ambiguous; a NIC rename during an unattended udev/systemd upgrade drops the node off the network | Accepted. **Dock power loss (seen 2026-12-14, charger test):** with the charger in the dock, unplugging it cut the dock's power; the NIC left USB 3 (`usb 4-1.2 disconnect`), came back on USB 2 only, and the Alpine Ridge Thunderbolt xHCI buses stayed empty (`thunderbolt ... device links to tunneled native ports are missing!`). Alpine Ridge does not reliably re-form USB 3 tunnels on Linux after a hot-plug or dock power loss; only a reboot recovers it. The dock needs its own power, so it loses power on every mains outage regardless of where the charger is plugged in (the switch and UniFi gateway at Steg are down then too); what matters is unattended recovery when power returns. Mitigation: after a power loss the dock comes back on USB 2 only and `lan0` stays missing; `lan0-watchdog` (reboot after 300 s without `lan0`/IPv4, 10 min boot grace, max 3 reboots/h and 6/24 h, fails closed if its state cannot be written); ModemManager purged and masked (it claimed `lan0` as a modem port); `lan0` returns after the reboot. Longer outage: the MacBook runs on battery, upower powers it off at 10 % and `AutoBoot=%03` boots it when power returns. **Simulated dock power cut passed (2026-12-14, P0.14).** Optional hardening, open (D14): replace the OWC dock with a bus-powered USB-C Ethernet adapter, e.g. the Lenovo ThinkPad adapter (r8152, already in the netplan driver list); the battery keeps it powered through outages and the hot-plug issue is avoided. Documented expectation (30-70 MB/s); consumers schedule big jobs at night. Strain relief for the cable, adapter in a port that is not bumped. `dmesg` check for USB resets in the dry run (P0.15). Match by driver, not name, so `lan0` survives udev re-triggers (tested with `udevadm trigger --action=add`, udevd restart and `daemon-reexec`). Spare dock: check its driver is in the netplan list, plug it in and reboot (UniFi fixed IP needs the new MAC) |
| **Lid-closed thermals.** The MacBook exhausts through the hinge vents; closed and stacked or in a cupboard it runs hotter | Thermal throttling, fan noise, faster battery ageing | Lid switch ignored (runs open or closed), `mbpfan` + SMC fan control, standing on a hard surface with free hinge vents. Check `sensors` under load in the dry run (P0.15) and after P7; if the CPU sits near `max_temp` lower the `mbpfan` thresholds or run with the lid open |
| **DS213+ age.** DSM 6.2 is end of life (no security fixes since 2024-10-01). Disks are old and unknown | Vulnerable NAS; disk failure | Full wipe, SMART extended test before use, RAID 1, weekly SMART quick + monthly extended test with e-mail. NAS reachable only from the server subnet: no QuickConnect, no UPnP, no port forwards. **The DSM firewall is disabled by owner choice (2026-12-15)**, so the only remaining NFS access control is the export rule (host 10.97.10.101 only) plus the network itself. Replace disks if any reallocated or pending sectors (DECIDE D12) |
| **"Everyone: Allow Read & Write" on the share.** Needed so uid 1000 (no DSM user) can write through the Synology ACL | Any host that can reach the share can read and write it | Relies on the NFS export rule (host 10.97.10.101 only) and on keeping SMB/AFP access to this share off (SMB state not confirmed; keep it off) |
| **AIStor Free terms.** Standalone only, no HA, no SLA/support. License expiry moves the server into restricted states. AIStor Free does not allow encryption at rest | No support; data unavailable if the license lapses | License in Infisical. The Free licence has no expiry (OV-7: `mc license info` Expiry N/A), so no renewal reminder; re-check the expiry whenever the licence JWT is replaced (runbook P8.5). Encryption at rest out of scope |
| **No BMC/IPMI.** No remote power button or remote console | A hang or a shutdown needs someone at Steg | `AutoBoot=%03` (P0.9) powers on when AC returns; upower powers off cleanly before the battery is empty. Edge case: if AC returns during the shutdown, there is no "AC connected" event and the Mac stays off until someone presses the power button. Hangs: someone on site holds the power button. Built-in display and a USB keyboard as console |
| **Apple NVMe on Linux.** Apple's NVMe controller needed quirks in older kernels | I/O errors, suspend/resume issues | Low risk: the quirks have been in mainline for years and suspend is masked. SMART via `nvme smart-log /dev/nvme0` (`nvme-cli`) and `smartctl -a /dev/nvme0` |
| **Single node** | Any hardware failure stops S3 at Steg | Accepted (secondary target). k3s state backup + Git make a rebuild a few hours |
| **Ubuntu 26.04 userland.** 26.04 defaults to Rust coreutils (uutils) and sudo-rs | Script behaviour differences | Low risk, the scripts use standard flags. Watch `bootstrap-host.sh`, `install-k3s.sh` and `k3s-state-backup.sh` on first run |
| **Kernel 7.0 with Cilium 1.20.5 / k3s v1.36** is unverified | CNI or envoy failures | The dry run (P0.15) validates it (OV-1). Fallback: 24.04 |
| **Remote site** | No hands on site most of the time | Dry run in Balzers in P0, static IP, no dependency on Balzers for booting (NFS by IP, Cilium via loopback). Unattended upgrades with a reboot window (DECIDE D7) |
| **Inter-site link** | Consumers at Balzers cannot reach S3 when Site Magic is down | Accepted. Consumers retry; backups are not latency-critical |

---

## Open DECIDE items

Each one is resolved in the runbook step named and recorded here.

| ID | Question | Default | Step |
| --- | --- | --- | --- |
| D1 | Steg host IPs and VLAN: gateway, NAS and node IPs, LB pool, DHCP range. **Decided 2026-12-13, NAS changed 2026-12-14:** subnet 10.97.10.0/24, gateway .1, NAS .3 (not .2), node .101, LB pool .200-.220 (Gateway .200, S3 .201) | [Network](#network) table | P0.2 |
| D2 | Tailscale route to Steg. **Decided 2026-12-13, corrected 2026-12-16:** k3s-ste-1 advertises 10.97.0.0/16 from its own `tailscale-operator` and, as observed in P7, is the primary router for it (laptop to Tailscale to k3s-ste-1 directly). The Balzers Connectors advertise the prefix too but it was most likely never approved for them; approving it in the Tailscale admin console would make them failover (optional, owner has not decided). One primary router per prefix. Branch `feat/tailscale-route-steg` is not merged (kept as is) | Decided | P0.7a, P7.9 |
| D3 | Admin user name on the node. **Decided 2026-12-13:** `niklas`, key-only SSH with the owner's ed25519 public key (imported by the installer; `bootstrap-host.sh` ensures it and turns password SSH off) | Decided | P0.2 |
| D4 | NFS asynchronous writes on the DSM rule | **Decided 2026-12-16: off** (safer for S3 data; slower) | P2.8 |
| D5 | NFS version | **Re-decided 2026-12-16: NFSv3**, because NFSv4.0 on DSM 6.2.4 uses name-based idmapping (nobody, chown EINVAL). Was 2026-12-15: NFSv4.0 (no 4.1 offered). Tested from the node: chown/chmod, uid 1000 create/mkdir/rename/delete, setgid, flock and POSIX locks all work | P2.9, P3.3 |
| D6 | Target of the k3s state backup | `s3.bal.949x.net`, dedicated bucket `k3s-ste-1-state-backup` and dedicated user (see [State backup protection](#state-backup-protection)) | P8.2 |
| D7 | Unattended-upgrades: security only, automatic reboot and its window | Security only, automatic reboot at 04:30 when a package needs it. **Decided 2026-12-16: default, owner-accepted 2026-12-16** (`/etc/apt/apt.conf.d/52unattended-upgrades-local`, Ubuntu default origins, no `-updates`) | P8.1 |
| D8 | Policy of the `GLOBAL_RW` user: built-in `readwrite`, or bucket-scoped from `misc/s3/custom-bucket-rw-policy.json` | Match whatever Balzers uses (check in P0.2). **Decided 2026-12-16:** built-in `readwrite`, created manually by the owner (P7.4). A declarative option exists, an AIStor `AdminJob` CR (`aistor.min.io/v1alpha1`) with ops `admin/user/add` and `admin/policy/attach` (the ObjectStore CRD has no `users` field); the owner rejected it in favour of the manual step. OV-10 was not checked, `readwrite` was chosen directly | Decided | P7.4 |
| D9 | Protection of the S3 data on the NAS: none (secondary target), bucket versioning, or Hyper Backup of the share to a USB disk | None. **Decided 2026-12-16:** no extra copy of the MinIO data (no bucket versioning, no Hyper Backup). Steg is itself the off-site copy; the originals live at Balzers and on the clients. Revisit if a bucket ever holds data that exists only at Steg, then consider versioning or Object Lock for that bucket (the `readwrite` policy can delete versions) | P8.4 |
| D10 | Console exposure if the Gateway + BackendTLSPolicy route fails | `s3Service.exposeConsole: true` (port 9443 on 10.97.10.201) | P7.6 |
| D11 | How the k3s-ste-1 values reach `main` (Argo CD tracks the default branch) | One PR with this branch, merged before P5 | P0.16 |
| D12 | Disk replacement threshold after SMART | Replace on any reallocated/pending sector or a failed extended test. **Decided 2026-12-16: use both disks** (extended tests passed) | P2.4 |
| D13 | TopoLVM on the `ubuntu-vg` free space (~360 GB), e.g. local AIStor data instead of NFS. Same approach as k3s-bal-1 (TopoLVM on LVM). Undecided; the free space is reserved either way | Not deployed; free VG space left unallocated | P0.11 (layout), later phase if chosen |
| D14 | Replace the OWC USB-C dock (needs its own power, comes back on USB 2 only after a power loss, recovered by `lan0-watchdog` reboot after 300 s) with a bus-powered USB-C Ethernet adapter, e.g. the Lenovo ThinkPad adapter (r8152, in the netplan driver list). The MacBook battery would keep it powered through outages and avoid the hot-plug issue. **Undecided.** | Keep the OWC dock; the watchdog recovers unattended | P0.14 result, before P8 |

---

## Open verification items

All are "verify during build". The runbook step tagged OV-n resolves each one; write the answer here.

- **OV-1** Cilium 1.20.5 on Ubuntu 26.04 (kernel 7.x, amd64) with the USB NIC: agent and `cilium-envoy` run without restarts and Cilium uses `lan0` as its device (P0.15, confirmed again in P4.3). _Answer: yes (P0.15, 2026-12-14): kernel 7.0.0-48-generic, k3s v1.36.7+k3s1, Cilium 1.20.5; `KubeProxyReplacement: True [lan0 ...]`, `Devices: [lan0]`, L2 announcements on, Wireguard up; agent, operator and `cilium-envoy` Running with 0 restarts after 7 min; `lan0` and SSH unaffected. Re-confirmed in P4.3 (2026-12-16, Steg, 10.97.10.101): same versions, `KubeProxyReplacement: True [lan0 10.97.10.101 ...]`, `Devices: [lan0]`, Wireguard, agent, operator and `cilium-envoy` Running with 0 restarts._
- **OV-2** DSM version on the DS213+ (expected: 6.2.4 is the last) and the highest NFS version it offers (P2.2, P2.9). _Answer: DSM 6.2.4-25556 Update 9 (fresh install, 2026-12-15); the highest NFS version offered is v4.0 (no 4.1), but v3 was chosen (D5, 2026-12-16)._
- **OV-3** Disk model, size and SMART state of both NAS disks (P2.3). _Answer: both disks are WD Red WD30EFRX (3 TB, CMR); SMART extended tests passed on both (2026-12-16)._
- **OV-4** AIStor objects: the pool `labels` land on the MinIO pods; the console Service is `s3-console` (pinned with `objectStore.services.console.name`) and listens on port 9443; the auto-cert SANs include the name set in `consoleRoute.backendTLS.hostname` (P6.4). _Answer: yes (P6.4, 2026-12-16): pod `s3-pool-0-0` carries `homelab.949x.net/s3-endpoint=s3-ste` and the `s3-ste` EndpointSlice lists it; Service `s3-console` exists with port 9443; the operator auto-cert (issuer `k3s-server-ca`) has SAN `s3-console.aistor-objectstore.svc.cluster.local` (= `consoleRoute.backendTLS.hostname`). PVC Bound 2400Gi on `nfs-csi-retain`, NFSv3._
- **OV-5** MinIO serves the Let's Encrypt cert by SNI on :9000 while the operator auto-cert stays on (P7.2). _Answer: yes (P7.2, 2026-12-16): `s3.ste.949x.net:9000` serves `CN=s3.ste.949x.net` from Let's Encrypt (YR1, valid to 2027-03-16), with and without SNI, while the operator auto-cert serves the in-cluster names; `/minio/health/live` 200, curl verifies. Tested over Tailscale; not yet from the Balzers LAN._
- **OV-6** Cilium Gateway reaches the Console through the BackendTLSPolicy (P7.6). _Answer: yes (P7.6, 2026-12-16): BackendTLSPolicy `s3-console` and HTTPRoute `s3-console` Accepted/ResolvedRefs True; `https://s3-console.ste.949x.net` returns 200 with the `*.ste.949x.net` cert and the owner confirmed the Console loads. D10 not needed._
- **OV-7** The operator accepts the AIStor Free license from the `minio-license` Secret; license expiry date (P6.3). _Answer: yes (P6.3/P7.3, 2026-12-16): the operator loaded the licence from `minio-license` (one `No MinIO license found` during startup, none after). `mc license info ste`: plan FREE, AIStor, 1 node, 10 TiB capacity limit, issued 2026-12-16, **Expiry N/A** (the JWT has no `exp` claim), so no renewal date. The Free plan does not offer tiering (operator log)._
- **OV-8** Site Magic routes 10.97.10.0/24 (including the L2 LB IPs) to and from Balzers (P1.5, P7.1). _Answer: routes yes (OSPF both ways, P1.5, 2026-12-16); traffic needed explicit UniFi zone-firewall policies on both consoles (runbook P1.4). the UniFi ARP check and the Balzers LAN test of the L2 LB IPs (P7.1) were closed by owner decision 2026-12-16, not performed; first sign in P4.4 (2026-12-16): `curl` from Balzers to 10.97.10.200:80 returned 301 (ICMP to .200 gets no answer)._
- **OV-9** Cilium writes its CNI config to `/etc/cni/net.d/05-cilium.conflist` (the standard path k3s's containerd uses without flannel) and the node goes Ready (P0.15, P4.3). _Answer: yes (P0.15, 2026-12-14): k3s's containerd config sets no CNI dirs (defaults `/opt/cni/bin`, `/etc/cni/net.d`); Cilium wrote `/etc/cni/net.d/05-cilium.conflist` with chart-default `cni.binPath`/`confPath` and the node went Ready. Re-confirmed in P4.3 (2026-12-16): `05-cilium.conflist` is the only file, node Ready._
- **OV-10** The consumer policy that Balzers' `GLOBAL_RW` user has (input for D8) (P0.2). _Answer: not checked; D8 chose built-in `readwrite` directly (2026-12-16)._

---

## Out of scope

| Item | Note |
| --- | --- |
| Replication, mirroring, site replication between `s3.bal` and `s3.ste` | Owner decision: separate target, written directly |
| Changing other consumers to write to `s3.ste` | Velero on `zendo` and `omni-local` does (see [S3 conventions](#s3-conventions)); the others are done later per consumer |
| Monitoring (Prometheus, Loki, Alloy) on k3s-ste-1 | Later, for example Alloy remote-write to Balzers. Until then: Argo CD health and `mc admin info` |
| external-dns | Four static records |
| Velero on k3s-ste-1 | Nothing stateful besides MinIO data (on the NAS) and k3s state (own backup) |
| Encryption at rest (KMS/KES) | AIStor Free does not allow it |
| More nodes, HA | Single node by design |
| Workload apps (`app-settings` repo) | `projects.workloads.enabled: false` |
