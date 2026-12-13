# k3s-ste-1 runbook

Execution layer for the plan [`k3s-ste-1.md`](k3s-ste-1.md). The plan says what and why. This runbook says what happens next, who does it, how to check it, and where we are. It is the **single source of progress**.

## Current position

➡️ **Next: P0.1**
⏳ **Waiting (deferred steps that are due later):** none

---

## Operating rules for the agent

### On start

1. Read this runbook. Find **Current position**.
2. Read the plan sections that the next step links to, plus that phase's Gate line.
3. Tell the user where we are, the next step and its owner. **Wait for a go.**

### Pace

One step at a time. After a step is ticked and logged, propose the next one and wait for a go.

### Step ownership

| Owner | Meaning |
| --- | --- |
| `agent` | Repo changes, `kubectl` / `helm` / `ssh` runs and checks. Do it, then show the result |
| `user` | Physical or console work: Pi, SSD, NAS, DSM UI, UniFi, Cloudflare, Infisical, GitHub, SUBNET. Give exact instructions, wait for the user to confirm, then check what you can |
| `together` | A decision or a review. Prepare the options, let the user decide, record the outcome |

### Confirmation

Before anything irreversible or outward-facing, state exactly what will happen and get an explicit yes: ⚠️ steps, the NAS wipe, DNS changes, every `git push` and merge.

### Secrets

Never print secret values. Commands that read secrets (Infisical, `kubectl create secret`, `mc alias set` with keys) are run by the user with the `!` prefix, or wrapped so the value never reaches the transcript.

### Tracking (after every completed step)

1. Tick the step's checkbox (`- [ ]` to `- [x]`).
2. Move the **Current position** marker.
3. Append a dated line to the [Session log](#session-log).

If a step stops halfway, log a `partial` line with the exact resume point.

### DECIDE steps and OV items

A `DECIDE` step fills a gap the plan leaves open: present the options, let the user choose, record the outcome in the plan's [Open DECIDE items](k3s-ste-1.md#open-decide-items) table, log it as `decision`. Steps tagged 🔎 OV-n resolve [open verification item](k3s-ste-1.md#open-verification-items) n: write the answer into the plan.

### Legend

`[owner]` after each step title. **Do** lists the actions, **Expect** the result, **If not** the what-if or rollback. ⚠️ marks an irreversible step.

Command conventions: `$PI` is `niklas@k3s-ste-1.ste.949x.net` (from P3 on; the DHCP IP during the home dry run). `KUBECONFIG=~/.kube/k3s-ste-1.yaml`. Repo root is the working directory. The version helper used below:

```bash
ver() { awk -v app="$1" '$1==app":"{f=1;next} f&&/targetRevision:/{print $2; exit}' \
  apps/argocd-apps/settings/k3s-ste-1/k3s-ste-1-argocd-apps-helm-values.yaml; }
```

---

## Phase 0: At home, before travel

Plan: [Decisions](k3s-ste-1.md#decisions). Repo, accounts, Pi preparation and a dry run on the home LAN. Nothing at Steg is touched.

- [ ] **P0.1 Review the plan** `[together]`
  - Do: walk the user through the plan's Decisions table, Risks and Out of scope, one block at a time.
  - Expect: each row accepted or corrected; corrections edited into the plan.

- [ ] **P0.2 DECIDE D1, D3; check OV-10** `[together]` 🔎 OV-10
  - Do:
    1. D1: decided 2026-12-13 (subnet 10.97.10.0/24, gateway .1, NAS .2, Pi .101, LB pool .200-.220, Gateway .200, S3 .201; see the [network table](k3s-ste-1.md#network)). Only VLAN and DHCP range remain to confirm on site. If an IP changes: edit the plan table, then every file that repeats it (`grep -rn "10.97.10" apps clusters`).
    2. D3: decided 2026-12-13: admin user `niklas` with the owner's ed25519 key (in `clusters/k3s-ste-1/cloud-init/user-data`).
    3. OV-10: user runs `mc admin user info bal <GLOBAL_RW access key>` (alias for `s3.bal.949x.net`) and reads out the attached policy name only. That is the input for D8.
  - Expect: decisions recorded in the plan; `grep -rn "10.97.10" apps clusters` shows consistent values.

- [ ] **P0.3 Review the repo changes** `[together]`
  - Do: show the diff of branch `feat/k3s-ste-1` against `main`. Re-run the render check:
    ```bash
    for i in omni-local zendo k3s-ste-1; do
      helm template argocd-apps apps/argocd-apps/helm -f apps/argocd-apps/settings/$i/$i-argocd-apps-helm-values.yaml >/tmp/aa-$i.yaml
      helm template cilium-config apps/cilium/helm/cilium-config -n kube-system -f apps/cilium/settings/$i/$i-cilium-config-helm-values.yaml >/tmp/cc-$i.yaml
    done
    # Clean export of main (untracked new files in the working tree cannot leak into it).
    rm -rf /tmp/main && mkdir -p /tmp/main && git archive main | tar -x -C /tmp/main
    for i in omni-local zendo; do
      helm template argocd-apps /tmp/main/apps/argocd-apps/helm -f /tmp/main/apps/argocd-apps/settings/$i/$i-argocd-apps-helm-values.yaml >/tmp/aa-$i-main.yaml
      helm template cilium-config /tmp/main/apps/cilium/helm/cilium-config -n kube-system -f /tmp/main/apps/cilium/settings/$i/$i-cilium-config-helm-values.yaml >/tmp/cc-$i-main.yaml
    done
    for i in omni-local zendo; do diff /tmp/aa-$i-main.yaml /tmp/aa-$i.yaml; diff /tmp/cc-$i-main.yaml /tmp/cc-$i.yaml; done
    ```
    Works the same before and after the branch is committed.
  - Expect: cilium-config identical for omni-local and zendo. argocd-apps differs only in the shared `infra` AppProject (`https://helm.min.io/` and the two aistor namespaces added). k3s-ste-1 renders 8 Applications: aistor-objectstore, aistor-operator, argocd, cert-manager, cilium, csi-driver-nfs, external-secrets, gateway-api-crds.
  - If not: fix before anything reaches `main`.

- [ ] **P0.4 Infisical machine identity** `[user]`
  - Do (Infisical UI, eu.infisical.com): Organization > Access Control > Identities > Create identity `k3s-ste-1`, auth method Universal Auth. Add it to project `homelab` with a read-only role on env `prod`. Create a client secret. Store client ID and secret in Infisical at `/infisical/K3S_STE_1_INFISICAL_CLIENT_ID` and `/infisical/K3S_STE_1_INFISICAL_CLIENT_SECRET`.
  - Expect: user confirms. Agent sees nothing secret.

- [ ] **P0.5 Infisical S3 secrets** `[user]`
  - Do: create folder `/minio-aistor-s3-ste` in project homelab, env prod, with:

    | Key | Value |
    | --- | --- |
    | `K3S_STE_1_ROOT_USER` | e.g. `ste-root` |
    | `K3S_STE_1_ROOT_PASSWORD` | `openssl rand -base64 36 \| tr -d '/+=' \| head -c 40` |
    | `GLOBAL_RW_ACCESS_KEY` | `openssl rand -hex 10` |
    | `GLOBAL_RW_SECRET_KEY` | `openssl rand -base64 36 \| tr -d '/+=' \| head -c 40` (URL-safe, used in `MC_HOST_*`) |
    | `K3S_STE_1_AISTOR_LICENSE` | filled in P0.6 |

  - Expect: user confirms the five keys exist (the license may still be empty).

- [ ] **P0.6 AIStor Free license** `[user]` 🔎 OV-7 (part)
  - Do: sign up for AIStor Free at https://min.io/pricing (SUBNET account). Download the license file (a JWT). Paste its content into `/minio-aistor-s3-ste/K3S_STE_1_AISTOR_LICENSE`. Note the expiry date shown in SUBNET.
  - Expect: user confirms; expiry date logged.

- [ ] **P0.7 GitHub OAuth app for Argo CD** `[user]`
  - Do: GitHub > Settings > Developer settings > OAuth Apps > New. Name `Argo CD k3s-ste-1`, homepage `https://argocd.ste.949x.net`, callback `https://argocd.ste.949x.net/api/dex/callback`. Generate a client secret. Store in Infisical `/argocd/K3S_STE_1_GITHUB_OIDC_CLIENT_ID` and `/argocd/K3S_STE_1_GITHUB_OIDC_CLIENT_SECRET`.
  - Expect: user confirms.

- [ ] **P0.7a Tailscale OAuth client and route** `[user]`
  - Context: D2 decided 2026-12-13: Steg advertises 10.97.0.0/16 itself via its own `tailscale-operator` (Connector `k3s-ste-1-local-networks-subnet-router`), so it works when Balzers is down. The UniFi Site Magic mesh stays the primary site-to-site path.
  - Do (user):
    1. Tailscale admin console > Settings > OAuth clients: create a client for k3s-ste-1 with the same scopes and tags as the existing clusters' operator clients (omni-local, zendo; compare their `tag:` entries and ACL `tagOwners`).
    2. Store client ID and secret in Infisical (project `homelab`, env `prod`) at `/tailscale/K3S_STE_1_TS_OPERATOR_CLIENT_ID` and `/tailscale/K3S_STE_1_TS_OPERATOR_CLIENT_SECRET`.
    3. After the Connector is up (P6), approve the advertised route 10.97.0.0/16 in the admin console (Machines > `k3s-ste-1-local-networks-subnet-router` > Edit route settings), or add it to `autoApprovers.routes` in the tailnet policy beforehand.
  - Expect: user confirms. Agent sees nothing secret. Do not merge branch `feat/tailscale-route-steg`.

- [ ] **P0.7b Infisical offline project for the age key** `[user]`
  - Context: accepted 2026-12-13. The cluster identities read all of `homelab`/`prod`, so the backup age private key must live elsewhere.
  - Do (user): create a separate Infisical project (or environment) that no machine identity can read, with folder `/k3s-ste-1-offline`. The key itself is stored there in P8.2.
  - Expect: user confirms the project exists and no machine identity has access.

- [ ] **P0.8 ⚠️ Cloudflare DNS records** `[user]`
  - Do: zone `949x.net`, DNS only (grey cloud), TTL auto: `*.ste` A 10.97.10.200, `s3.ste` A 10.97.10.201, `nas.ste` A 10.97.10.2, `k3s-ste-1.ste` A 10.97.10.101 (values from D1).
  - Expect: `for h in x.ste s3.ste nas.ste k3s-ste-1.ste; do dig +short $h.949x.net; done` prints .200, .201, .2, .101.

- [ ] **P0.9 Pi bootloader: update and USB boot order** `[user]`
  - Do:
    1. Raspberry Pi Imager > Device "Raspberry Pi 4" > OS "Misc utility images" > "Bootloader (Pi 4 family)" > "USB Boot". Write it to a spare SD card.
    2. Pi without SSD: insert the SD card, power on. Wait until the green LED blinks steadily (or the HDMI screen turns green), about 10 s. Power off, remove the SD card.
  - Expect: checked in P0.10 (`BOOT_ORDER=0xf14`, bootloader date 2022-11-25 or later).
  - If not: repeat with a freshly written card; check the PSU (official 5.1 V / 3 A).

- [ ] **P0.10 Flash the SSD, home dry run** `[together]` 🔎 OV-1, OV-9
  - Do (user):
    1. Imager > Device "Raspberry Pi 4" > OS "Other general-purpose OS" > Ubuntu > latest **Ubuntu Server 24.04.x LTS (64-bit)** > storage: the USB SSD. At "use OS customisation?" choose **No**.
    2. Re-plug the SSD. On the `system-boot` volume:
       ```bash
       B=/Volumes/system-boot
       cp clusters/k3s-ste-1/cloud-init/user-data "$B/user-data"   # user niklas + public key already set
       printf 'version: 2\nethernets:\n  eth0:\n    dhcp4: true\n    optional: true\n' > "$B/network-config"   # home DHCP
       sed -i '' '1 s/$/ cgroup_memory=1 cgroup_enable=memory/' "$B/cmdline.txt"
       cat "$B/cmdline.txt"   # still one line, ends with the cgroup flags
       ```
    3. SSD into the **blue** USB 3 port, network cable, power on. Find the IP in UniFi (client `k3s-ste-1`). Wait about 10 min (package upgrade plus one reboot).
  - Do (agent, `PI=niklas@<dhcp-ip>`):
    ```bash
    ssh $PI 'cloud-init status --wait; lsb_release -ds; uname -r; lsblk -o NAME,SIZE,MOUNTPOINT | head'
    ssh $PI 'grep -E "CONFIG_ARM64_VA_BITS=|CONFIG_PGTABLE_LEVELS=" /boot/config-$(uname -r)'   # OV-1
    ssh $PI 'sudo rpi-eeprom-update; sudo rpi-eeprom-config | grep BOOT_ORDER'
    ssh $PI 'cat /proc/cmdline | tr " " "\n" | grep cgroup; swapon --show; sudo dmesg | grep -iE "uas|reset" | tail'
    scp -r clusters/k3s-ste-1 $PI:~/ && ssh $PI 'sudo ~/k3s-ste-1/scripts/install-k3s.sh'
    ssh $PI 'sudo cat /etc/rancher/k3s/k3s.yaml' | sed -e "s#127.0.0.1#<dhcp-ip>#" > ~/.kube/k3s-ste-1-dryrun.yaml
    export KUBECONFIG=~/.kube/k3s-ste-1-dryrun.yaml
    helm repo add cilium https://helm.cilium.io/ && helm repo update cilium
    helm upgrade --install gateway-api-crds apps/gateway-api-crds/helm -n kube-system \
      -f apps/gateway-api-crds/settings/k3s-ste-1/k3s-ste-1-gateway-api-crds-helm-values.yaml
    helm upgrade --install cilium cilium/cilium --version "$(ver cilium)" -n kube-system \
      -f apps/cilium/settings/global-cilium-helm-values.yaml -f apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-helm-values.yaml
    kubectl -n kube-system rollout status ds/cilium --timeout=10m
    kubectl get nodes -o wide                                   # Ready
    ssh $PI 'sudo ls /etc/cni/net.d/'                            # 05-cilium.conflist (OV-9)
    sleep 300; kubectl -n kube-system get pods -l k8s-app=cilium-envoy   # Running, RESTARTS 0
    kubectl -n kube-system logs ds/cilium-envoy | grep -iE "tcmalloc|mmap" || echo "no tcmalloc errors"
    kubectl -n kube-system exec ds/cilium -- cilium-dbg status --brief
    ```
  - Expect: Ubuntu 24.04.x, root on the SSD (`sda2` on `/`), BOOT_ORDER `0xf14`, bootloader 2022-11-25 or newer, cgroup flags present, no swap, install script prints only `ok` lines, node Ready, `cilium-envoy` Running without restarts for 5 min. Record the VA bits and the envoy result as OV-1 and the CNI path as OV-9.
  - If envoy crash-loops with tcmalloc/mmap errors: set `envoy.enabled: false` in `apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-helm-values.yaml`, re-run the cilium `helm upgrade`, check the agent pod (Envoy runs inside it). If that also fails: stop and agree the plan's fallback 2 with the user (Gateway API off on this cluster).
  - If the node stays NotReady: check where k3s's containerd looks for CNI config with `sudo grep -E 'bin_dirs?|conf_dir' /var/lib/rancher/k3s/agent/etc/containerd/config.toml`. With `flannel-backend: none` it should be unset or `/opt/cni/bin` + `/etc/cni/net.d`; if it differs, set `cni.binPath` / `cni.confPath` in the cilium instance values to match.
  - If USB resets show up in `dmesg`: add `usb-storage.quirks=<vid>:<pid>:u` (from `lsusb`) to `cmdline.txt`, reboot, re-check.

- [ ] **P0.11 DECIDE D11: get the values to `main`** `[together]`
  - Context: Argo CD tracks the default branch. The k3s-ste-1 values must be on `main` before P5.4. The change to existing clusters is only the `infra` AppProject addition (P0.3).
  - Do: once the user approves, commit (Conventional Commits, e.g. `feat(k3s-ste-1): add Steg site cluster and AIStor S3 target`), push, open a PR, merge. Confirm each push/merge.
  - Expect: PR merged; Argo CD on omni-local and zendo stays Synced (the AppProject change applies cleanly).

- [ ] **P0.12 Reset the dry run and set the static network** `[together]`
  - Do (agent, still at home on the DHCP IP):
    ```bash
    ssh $PI 'sudo ip link delete cilium_host; sudo ip link delete cilium_net; sudo ip link delete cilium_vxlan; \
      sudo sh -c "iptables-save | grep -iv cilium | iptables-restore; ip6tables-save | grep -iv cilium | ip6tables-restore"; \
      sudo /usr/local/bin/k3s-uninstall.sh'
    # Static Steg config for the next boot. cloud-init only renders the network on the first boot,
    # so write netplan directly. The repo file has a top-level `network:` key, so it is a valid
    # netplan file as-is. Keep the DHCP file as the rollback copy, then validate the new one.
    scp clusters/k3s-ste-1/cloud-init/network-config $PI:/tmp/network-config
    ssh $PI 'sudo cp -a /etc/netplan/50-cloud-init.yaml /root/50-cloud-init.yaml.dhcp && \
      sudo install -m 0600 /tmp/network-config /etc/netplan/50-cloud-init.yaml && \
      sudo netplan generate && echo netplan-ok'
    # Only after netplan-ok: stop cloud-init from rewriting the network, then power off.
    ssh $PI 'sudo install -m 0644 /tmp/network-config /boot/firmware/network-config && \
      echo "network: {config: disabled}" | sudo tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg && \
      sudo shutdown -h now'
    ```
    Do **not** run `netplan apply` at home: the static Steg address would cut the session. `netplan generate` only validates and writes the files for the next boot.
  - Expect: `netplan-ok`, then the Pi powers off. k3s is gone; the OS, user and packages stay.
  - If `netplan generate` fails (the second command is not run): roll back with `ssh $PI 'sudo install -m 0600 /root/50-cloud-init.yaml.dhcp /etc/netplan/50-cloud-init.yaml && sudo netplan generate'`, fix the repo file, repeat. Do not power off with a broken netplan.
  - Rollback later (Pi must go back on DHCP, e.g. the Steg IPs change): on the Pi `sudo install -m 0600 /root/50-cloud-init.yaml.dhcp /etc/netplan/50-cloud-init.yaml && sudo netplan generate` before shutdown; without network access, do the same on the SSD's root partition from a Linux machine (P3.1).

- [ ] **P0.13 GATE Phase 0** `[together]`
  - Gate:
    - [ ] D1, D2, D3 decided; repo changes reviewed and on `main` (P0.2, P0.3, P0.11)
    - [ ] Infisical identity, S3 keys, license, Argo OAuth secrets, Tailscale OAuth keys, offline project exist (P0.4-P0.7b)
    - [ ] DNS records resolve (P0.8)
    - [ ] Dry run passed: node Ready, envoy OK or fallback chosen (P0.10)
    - [ ] Pi powered off with static netplan (P0.12)
  - Pack: Pi + PSU, SSD (attached), network cable, the spare SD card with the USB-boot bootloader image, micro-HDMI cable (to watch the boot).

---

## Phase 1: Steg network

Plan: [Network](k3s-ste-1.md#network). UniFi only.

- [ ] **P1.1 Server network** `[user]`
  - Do: UniFi Network (Steg site) > Settings > Networks > New: name `ste-servers`, gateway/subnet `10.97.10.1/24`, VLAN per D1, DHCP server on, range per D1 (default `10.97.10.21-10.97.10.99`), DNS: gateway.
  - Expect: network exists; the DHCP range excludes .1-.20, .100-.120 and .200-.220.

- [ ] **P1.2 Switch ports** `[user]`
  - Do: put the ports for the Pi and the NAS on `ste-servers` (native/untagged).
  - Expect: a laptop on that port gets an address from the range.

- [ ] **P1.3 Fixed IPs** `[user]`
  - Do: fixed IP 10.97.10.2 for the NAS (by MAC, once it is connected in P2) and 10.97.10.101 for the Pi (the Pi is static anyway; the reservation stops DHCP from handing out .101).
  - Expect: both visible under Client Devices once connected.

- [ ] **P1.4 Site Magic and firewall** `[user]`
  - Do: UniFi Site Manager > Site Magic: both sites connected and `ste-servers` included in the routed networks. Firewall: allow Balzers networks to `ste-servers`: ICMP (P1.5 pings), TCP 22 (SSH to the Pi), 80 (Gateway http-to-https redirect, tested in P4.4), 443 (Gateway), 5001 (DSM), 6443 (k3s API), 9000 (S3); add TCP 9443 only if D10 picks `s3Service.exposeConsole` (Console on 10.97.10.201:9443, P7.6). And `ste-servers` to Balzers (TCP 9000 to `s3.bal`, 443 outbound).
  - Expect: Site Magic shows the tunnel up with 10.97.10.0/24 listed.

- [ ] **P1.5 Routing check, both directions** `[together]` 🔎 OV-8 (part)
  - Do: from a Balzers machine: `ping -c3 10.97.10.1` and `traceroute 10.97.10.1`. From a laptop on `ste-servers`: `ping -c3 10.96.10.2`, `curl -sI https://s3.bal.949x.net:9000/minio/health/live`.
  - Expect: replies both ways; the traceroute goes through the Site Magic tunnel, not the internet.
  - If not: check that the Site Magic network list includes both subnets and the firewall rules; nothing later works without this.

- [ ] **P1.6 Tailscale route (D2, decided)** `[agent]`
  - Context: decided 2026-12-13: Steg advertises 10.97.0.0/16 from its own k3s-ste-1 Tailscale Connector (P0.7a, verified in P7.9). Branch `feat/tailscale-route-steg` is not merged. Site Magic stays the primary site-to-site path. Nothing to do here.

- [ ] **P1.7 GATE Phase 1** `[together]`
  - Gate: [ ] `ste-servers` exists with the right DHCP range · [ ] routing works both ways (P1.5).

---

## Phase 2: Synology DS213+ full wipe and setup

Plan: [Storage](k3s-ste-1.md#storage). The NAS may be fully wiped (owner decision). DSM 6.2 menu names are given; minor wording can differ.

- [ ] **P2.1 Inventory before the wipe** `[user]` 🔎 OV-2 (part), OV-3 (part)
  - Do: connect the NAS to `ste-servers`. Open `http://<nas-ip>:5000` (or find it with Synology Assistant / `find.synology.com`). Note: Control Panel > Info Center: model, DSM version and build. Storage Manager > HDD/SSD: model, capacity and health of each disk. Make sure nothing on it is still needed.
  - Expect: DSM version, disk models and sizes logged. The owner confirms the data can go.

- [ ] **P2.2 ⚠️ Full wipe and fresh DSM** `[user]` 🔎 OV-2
  - Do:
    1. Download the latest DSM 6.2.4 `.pat` for the **DS213+** from Synology's download centre (Archive). Note the build.
    2. If DSM is reachable: Control Panel > Update & Restore > System Reset (Reset tab) > **Erase all data**. Confirm with the admin password. The NAS reboots into "not installed".
    3. If DSM is not reachable (lost password): Mode 2 reset: press the reset button about 4 s until it beeps, release, press again within 10 s for about 4 s until it beeps three times. Mode 2 only reinstalls DSM and **keeps** the volumes: after step 4, delete the old volume and storage pool in Storage Manager.
    4. Install with Web Assistant (`find.synology.com`) using the manual `.pat` upload. Create a new admin account (not `admin`). Skip QuickConnect, skip recommended packages, skip auto-update.
  - Expect: DSM 6.2.4 running, no volume (or the old volume deleted). Record the exact DSM version as OV-2. Expected: no DSM 7 offer for this model.
  - If not: if the Web Assistant offers only "Reinstall" (keeps data), finish it, then delete the pool by hand (step 3).

- [ ] **P2.3 SMART extended test** `[user]` 🔎 OV-3
  - Do: Storage Manager > HDD/SSD > each disk > Health Info > S.M.A.R.T. > **Extended test** (several hours for 2 TB; both can run at once). Afterwards note per disk: model, capacity, power-on hours (9), reallocated sectors (5), pending sectors (197), offline uncorrectable (198), UDMA CRC errors (199), test result.
  - Expect: both tests "Normal"; attributes logged as OV-3.

- [ ] **P2.4 DECIDE D12: are the disks fit?** `[together]`
  - Do: compare P2.3 with D12's default threshold (replace on any reallocated/pending/uncorrectable sector or a failed test).
  - Expect: go with both disks, or the user replaces disks (then repeat P2.3 for the new ones).

- [ ] **P2.5 Storage pool and volume** `[user]`
  - Do: Storage Manager > Storage Pool > Create: RAID type **RAID 1** (or SHR, same with two equal disks), both disks, run the disk check (optional, slow). Then Volume > Create on that pool, file system **ext4** (the only option on this model), all space. Name stays `volume1`.
  - Expect: `volume1` healthy, size logged. Agent: if the usable size differs from 1800Gi, update `size` in `apps/aistor/settings/k3s-ste-1/k3s-ste-1-aistor-objectstore-helm-values.yaml` (cosmetic, NFS does not enforce it) via the normal PR path.

- [ ] **P2.6 Network and hardening** `[user]`
  - Do:
    - Control Panel > Network > Network Interface: static 10.97.10.2/24, gateway 10.97.10.1, DNS 10.97.10.1 (or keep DHCP with the P1.3 reservation). Server name `nas-ste`.
    - Regional Options > Time: NTP server `10.97.10.1` or `pool.ntp.org`.
    - Hardware & Power > HDD Hibernation: **never**. Power recovery: restart after power failure.
    - QuickConnect off; External Access > Router Configuration / UPnP off; no port forwards.
    - Security > Firewall: enable. Rules in order: allow all from 10.97.10.101; allow 5000/5001 from 10.96.0.0/16 and 10.97.10.0/24; deny all.
    - Security > Account: auto block on; disable the built-in `admin` account.
    - File Services: turn off AFP and anything not needed.
  - Expect: from Balzers, `dig +short nas.ste.949x.net` prints 10.97.10.2 and DSM loads at `https://10.97.10.2:5001` (`nc -vz nas.ste.949x.net 5001`). No ping from Balzers: the DSM firewall drops ICMP from everything but the Pi (the Pi pings the NAS in P3.2).

- [ ] **P2.7 Shared folder** `[user]`
  - Do: Control Panel > Shared Folder > Create `k8s-csi-driver-nfs` on volume1, hide in Network Places, **recycle bin off**, no encryption. Then File Station: create the sub-folder `k8s-csi-driver-nfs/k3s-ste-1`.
  - Expect: folder and sub-folder exist.

- [ ] **P2.8 NFS permission rule; DECIDE D4** `[user]`
  - Do: Shared Folder > `k8s-csi-driver-nfs` > Edit > NFS Permissions > Create:

    | Field | Value |
    | --- | --- |
    | Hostname or IP | `10.97.10.101` |
    | Privilege | Read/Write |
    | Squash | **No mapping** |
    | Security | `sys` |
    | Enable asynchronous | per D4 (default **off**) |
    | Allow connections from non-privileged ports | off |
    | Allow users to access mounted subfolders | **on** |

    Note the mount path shown at the bottom of the dialog.
  - Expect: mount path `/volume1/k8s-csi-driver-nfs` (matches the csi-driver-nfs values).

- [ ] **P2.9 Enable NFS; DECIDE D5** `[user]` 🔎 OV-2
  - Do: Control Panel > File Services > SMB/AFP/NFS tab (DSM 6.2) > NFS: **Enable NFS**, enable NFSv4 support. If there is a "Maximum NFS protocol" setting, pick the highest offered (NFSv4.1). Record which versions DSM offers.
  - Expect: OV-2 answered (highest NFS version). D5: if 4.1 is not offered, the agent changes `nfsvers=4.1` in `apps/csi-driver-nfs/settings/k3s-ste-1/k3s-ste-1-csi-driver-nfs-helm-values.yaml` to `nfsvers=4` (or `3`) before P6.

- [ ] **P2.10 SMART schedule, notifications, config backup** `[user]`
  - Do: Storage Manager > HDD/SSD > Test scheduling: quick test weekly, extended monthly. Control Panel > Notification: e-mail on disk/volume events. Control Panel > Update & Restore > Configuration Backup > Back up configuration: keep the `.dss` file off the NAS.
  - Expect: schedules visible; a test notification arrives.

- [ ] **P2.11 GATE Phase 2** `[together]`
  - Gate: [ ] NAS wiped, DSM 6.2.4 fresh (P2.2) · [ ] disks fit (P2.4) · [ ] RAID 1 ext4 volume (P2.5) · [ ] NFS rule and service on, version known (P2.8, P2.9) · [ ] hardening done (P2.6).

---

## Phase 3: Pi on site

- [ ] **P3.1 Connect and boot** `[user]`
  - Do: SSD in the blue USB 3 port, cable to a `ste-servers` port, power on.
  - Expect: after about 1 min the Pi shows up in UniFi as 10.97.10.101.
  - If not: check the switch port profile first. Connect HDMI to watch the boot (there is no console login: the user has no password). If the Pi does not boot from the SSD at all, run the spare bootloader card again (P0.9). If the network config is wrong, take the SSD to a Linux machine and fix `/etc/netplan/50-cloud-init.yaml` on the root partition (ext4).

- [ ] **P3.2 OS check** `[agent]` 🔎 OV-8 (part)
  - Do:
    ```bash
    ssh-keygen -R k3s-ste-1.ste.949x.net; ssh $PI 'hostname -f; ip -4 -br addr show eth0; ip route | head -2; \
      timedatectl | grep synchronized; ping -c2 10.96.10.2; ping -c2 10.97.10.2; \
      resolvectl domain eth0; getent hosts github.com'
    ```
  - Expect: `k3s-ste-1.ste.949x.net`, `10.97.10.101/24`, default via 10.97.10.1, clock synchronized, both pings answer, no search domain on eth0, `github.com` resolves to a public IP (not 10.97.10.200).
  - If the gateway hands out a search domain (`ste.949x.net`) via DHCP or `resolvectl domain` shows one: remove it (UniFi network setting / netplan). See the plan, Network, "No DNS search domain".

- [ ] **P3.3 NFS mount test** `[agent]`
  - Do:
    ```bash
    ssh $PI 'sudo mkdir -p /mnt/nfstest && sudo mount -t nfs -o nfsvers=4.1,hard 10.97.10.2:/volume1/k8s-csi-driver-nfs/k3s-ste-1 /mnt/nfstest && \
      sudo dd if=/dev/zero of=/mnt/nfstest/ddtest bs=1M count=1024 oflag=direct status=progress && \
      sudo dd if=/mnt/nfstest/ddtest of=/dev/null bs=1M iflag=direct status=progress && \
      sudo rm /mnt/nfstest/ddtest && sudo umount /mnt/nfstest'
    ```
    Use the NFS version from P2.9.
  - Expect: mount works, write and read rates logged (baseline for S3 throughput).
  - If `access denied`: NFS rule IP or "mounted subfolders" setting. If `Protocol not supported`: lower `nfsvers`.

- [ ] **P3.4 GATE Phase 3** `[together]`
  - Gate: [ ] Pi reachable by name from Balzers (P3.2) · [ ] NFS read/write works (P3.3).

---

## Phase 4: k3s and Cilium

Plan: [k3s](k3s-ste-1.md#k3s), [Cilium](k3s-ste-1.md#cilium). Same commands as [`clusters/k3s-ste-1/README.md`](../../clusters/k3s-ste-1/README.md) steps 1-2.

- [ ] **P4.1 Install k3s** `[agent]`
  - Do:
    ```bash
    scp -r clusters/k3s-ste-1 $PI:~/ && ssh $PI 'sudo ~/k3s-ste-1/scripts/install-k3s.sh'
    ```
  - Expect: every check `ok`, `[INFO] systemd: Starting k3s`, node listed as NotReady.
  - If a check fails: fix it (the script names it) and re-run; the script is idempotent.

- [ ] **P4.2 Kubeconfig** `[agent]`
  - Do:
    ```bash
    ssh $PI 'sudo cat /etc/rancher/k3s/k3s.yaml' \
      | sed -e 's#https://127.0.0.1:6443#https://k3s-ste-1.ste.949x.net:6443#' -e 's/: default$/: k3s-ste-1/' \
      > ~/.kube/k3s-ste-1.yaml && chmod 600 ~/.kube/k3s-ste-1.yaml
    export KUBECONFIG=~/.kube/k3s-ste-1.yaml; kubectl get nodes -o wide
    ```
  - Expect: `k3s-ste-1 NotReady control-plane ... v1.36.7+k3s1`, reached through the DNS name over Site Magic (certificate valid thanks to `tls-san`).

- [ ] **P4.3 Gateway API CRDs and Cilium** `[agent]` 🔎 OV-1, OV-9
  - Do: README step 2, first two commands (gateway-api-crds, cilium), then:
    ```bash
    kubectl -n kube-system rollout status ds/cilium --timeout=10m
    kubectl -n kube-system rollout status ds/cilium-envoy --timeout=10m
    kubectl get nodes
    kubectl -n kube-system exec ds/cilium -- cilium-dbg status --brief
    kubectl -n kube-system exec ds/cilium -- cilium-dbg status | grep -E "KubeProxyReplacement|Encryption|Host Routing"
    ssh $PI 'sudo ls /etc/cni/net.d/'                                     # 05-cilium.conflist (OV-9)
    kubectl run dnstest --rm -i --restart=Never --image=busybox:1.37 -- nslookup github.com
    ```
  - Expect: node Ready; KubeProxyReplacement True on `eth0`; Encryption Wireguard; `cilium-envoy` Running with 0 restarts (as in the dry run); `nslookup github.com` from the pod returns a public IP, **not** 10.97.10.200. Confirm OV-1 and OV-9.
  - If `github.com` resolves to 10.97.10.200: a search domain reached the pods (`kubectl run ... -- cat /etc/resolv.conf` shows `search ... ste.949x.net`). Remove it from the node (P3.2) and restart CoreDNS; ESO, Argo CD and cert-manager fail until this is fixed.
  - If envoy fails here but passed in P0.10: same fallback as P0.10.

- [ ] **P4.4 Cilium config and L2 check** `[agent]`
  - Do:
    ```bash
    helm upgrade --install cilium-config apps/cilium/helm/cilium-config -n kube-system \
      -f apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-config-helm-values.yaml
    kubectl get ciliumloadbalancerippool,ciliuml2announcementpolicy
    kubectl -n kube-system get gateway internal-gateway
    kubectl -n kube-system get svc cilium-gateway-internal-gateway
    kubectl -n kube-system get leases | grep l2announce
    curl -sI -H 'Host: test.ste.949x.net' http://10.97.10.200/     # from a Balzers machine
    ```
  - Expect: pool with 21 IPs; Gateway PROGRAMMED (TLS listener waits for its cert until cert-manager runs in P6); Service EXTERNAL-IP 10.97.10.200; a lease `cilium-l2announce-kube-system-cilium-gateway-internal-gateway` held by `k3s-ste-1`; `curl` returns `301` to https (the redirect route).
  - If no answer from Balzers: on the Pi `ip neigh` / UniFi ARP table for .200; check `devices`, the policy `interfaces`, and that .200 is outside the DHCP range.

- [ ] **P4.5 GATE Phase 4** `[together]`
  - Gate: [ ] node Ready (P4.3) · [ ] Envoy healthy or fallback applied (P4.3) · [ ] L2 IP .200 reachable from Balzers (P4.4).

---

## Phase 5: External Secrets and Argo CD

Order as in the other clusters' READMEs: ESO without values, bootstrap secret, ESO with values, Argo CD, argocd-init. Requires P0.11 (values on `main`).

- [ ] **P5.1 ESO without values** `[agent]`
  - Do: README step 3, first command.
  - Expect: `external-secrets` pods Running; CRDs present (`kubectl get crd | grep external-secrets.io`).

- [ ] **P5.2 Infisical bootstrap secret** `[user]`
  - Do: run README step 3's `kubectl create secret generic infisical-auth-credentials ...` with `!`, with an Infisical CLI session that can read `/infisical` (same login as `just generate`).
  - Expect: agent sees `kubectl -n external-secrets get secret infisical-auth-credentials` (names only).

- [ ] **P5.3 ESO with values** `[agent]`
  - Do: README step 3, last command. Then `kubectl get clustersecretstore infisical-secret-store`.
  - Expect: `READY True`, status `Valid`.
  - If not: wrong identity credentials or project access (P0.4); `kubectl describe clustersecretstore infisical-secret-store`.

- [ ] **P5.4 Argo CD** `[agent]`
  - Do: README step 4.
  - Expect: `kubectl -n argocd get applications` lists argocd-apps, then the 8 apps. The `cilium` app syncs without restarting the Cilium pods (`kubectl -n kube-system get pods -l k8s-app=cilium` age unchanged).
  - If `argocd-apps` is stuck with "app path does not exist": the values are not on `main` yet (P0.11).

- [ ] **P5.5 GATE Phase 5** `[together]`
  - Gate: [ ] ClusterSecretStore ready (P5.3) · [ ] Argo CD manages itself and shows all 8 apps (P5.4).

---

## Phase 6: Apps sync

- [ ] **P6.1 All apps synced** `[agent]`
  - Do: `kubectl -n argocd get applications -w` until done (Pi: allow 10-15 min).
  - Expect: all Synced/Healthy. `aistor-objectstore` may retry until the operator's CRD exists (by design).
  - If one stays OutOfSync: `kubectl -n argocd get application <app> -o jsonpath='{.status.conditions}'`.

- [ ] **P6.2 Certificates** `[agent]`
  - Do: `kubectl get certificate -A`.
  - Expect: `kube-system/ste-949x-net-tls` and `aistor-objectstore/s3-ste-949x-net-tls` READY True (DNS-01 takes 1-3 min).
  - If not: `kubectl get challenges -A`, `kubectl -n cert-manager logs deploy/cert-manager | tail`; check the `cloudflare-api-token` ExternalSecret.

- [ ] **P6.3 AIStor operator and license** `[agent]` 🔎 OV-7
  - Do:
    ```bash
    kubectl -n aistor-operator get externalsecret minio-license      # SecretSynced
    kubectl -n aistor-operator get pods
    kubectl -n aistor-operator logs deploy/object-store-operator | grep -i licen | tail -5
    ```
  - Expect: secret synced, operator pods Running, no license errors. Later (P7.3) `mc license info ste` shows the plan and expiry. Record as OV-7.

- [ ] **P6.4 Object store** `[agent]` 🔎 OV-4
  - Do:
    ```bash
    kubectl -n aistor-objectstore get objectstore,pods,pvc,svc
    kubectl -n aistor-objectstore get pods --show-labels | grep s3-endpoint
    kubectl -n aistor-objectstore get endpointslices -l kubernetes.io/service-name=s3-ste
    kubectl -n aistor-objectstore port-forward svc/s3-console 9443:9443 >/dev/null & sleep 3
    openssl s_client -connect 127.0.0.1:9443 -servername s3-console.aistor-objectstore.svc.cluster.local </dev/null 2>/dev/null \
      | openssl x509 -noout -subject -issuer -ext subjectAltName; kill %1
    ```
  - Expect: pod `s3-pool-0-0` Running; PVC Bound on `nfs-csi-retain` (a directory appears under `k8s-csi-driver-nfs/k3s-ste-1/aistor-objectstore/` in File Station); the pod has the `homelab.949x.net/s3-endpoint=s3-ste` label and the `s3-ste` EndpointSlice lists it; Service `s3-console` has port 9443; the SANs include the `consoleRoute.backendTLS.hostname` value. Record all as OV-4.
  - If the label is missing: set `s3Service.podSelector` to a label the operator puts on the pod. If the console Service is not `s3-console` (name pinned with `objectStore.services.console.name`), its port is not 9443, or the SAN differs: fix the objectstore values or `consoleRoute` in the aistor-config values (PR).
  - If the pod is Pending: `kubectl describe pvc`; NFS rule or `nfsvers` (P2.8, P2.9).

- [ ] **P6.5 GATE Phase 6** `[together]`
  - Gate: [ ] all Applications Synced/Healthy (P6.1) · [ ] both certs issued (P6.2) · [ ] license accepted (P6.3) · [ ] MinIO pod Running on NFS (P6.4).

---

## Phase 7: Verification

Run from a machine at **Balzers** unless noted, to prove the mesh path.

- [ ] **P7.1 L2 IPs from Balzers** `[agent]` 🔎 OV-8
  - Do: `kubectl -n aistor-objectstore get svc s3-ste` (EXTERNAL-IP 10.97.10.201); `nc -vz 10.97.10.201 9000`; `nc -vz 10.97.10.200 443`; user checks the UniFi ARP/client list shows .200 and .201 with the Pi's MAC.
  - Expect: both ports open from Balzers. OV-8 answered.

- [ ] **P7.2 TLS on s3.ste.949x.net:9000** `[agent]` 🔎 OV-5
  - Do:
    ```bash
    openssl s_client -connect s3.ste.949x.net:9000 -servername s3.ste.949x.net </dev/null 2>/dev/null \
      | openssl x509 -noout -subject -issuer -enddate
    curl -sS -o /dev/null -w '%{http_code}\n' https://s3.ste.949x.net:9000/minio/health/live
    ```
  - Expect: subject `CN=s3.ste.949x.net`, issuer Let's Encrypt, `200`. OV-5 answered.
  - If the operator's cluster-CA cert is served instead: stop and re-plan with the user (candidates: `certificates.disableAutoCert: true` with only the LE cert, and check how the operator then reaches MinIO).

- [ ] **P7.3 `mc` admin alias** `[user]`
  - Do (with `!`, values from Infisical):
    ```bash
    mc alias set ste https://s3.ste.949x.net:9000 "<K3S_STE_1_ROOT_USER>" "<K3S_STE_1_ROOT_PASSWORD>" --api S3v4 --path on
    mc admin info ste
    mc license info ste
    ```
  - Expect: 1 server, 1 drive online, region `ste`; license plan and expiry shown (OV-7, log the date).

- [ ] **P7.4 Read/write user; DECIDE D8** `[together]`
  - Do: user, with `!`:
    ```bash
    mc admin user add ste "<GLOBAL_RW_ACCESS_KEY>" "<GLOBAL_RW_SECRET_KEY>"
    mc admin policy attach ste readwrite --user "<GLOBAL_RW_ACCESS_KEY>"   # or the D8 choice
    ```
  - Expect: `mc admin user info ste <access key>` shows the policy. D8 recorded.

- [ ] **P7.5 Buckets, objects, lifecycle, throughput** `[together]`
  - Do: user creates alias `ste-rw` like P7.3 with the RW keys (`--path on`). Then:
    ```bash
    mc mb --region ste ste-rw/k3s-ste-1-smoke-test
    echo "hello from $(hostname)" | mc pipe ste-rw/k3s-ste-1-smoke-test/hello.txt
    mc cat ste-rw/k3s-ste-1-smoke-test/hello.txt
    mc ilm rule import ste-rw/k3s-ste-1-smoke-test < misc/s3/30d-retention-policy.json
    mc ilm rule ls ste-rw/k3s-ste-1-smoke-test
    head -c 1073741824 /dev/urandom > /tmp/1g.bin && time mc cp /tmp/1g.bin ste-rw/k3s-ste-1-smoke-test/
    time mc cp ste-rw/k3s-ste-1-smoke-test/1g.bin /tmp/1g.back && cmp /tmp/1g.bin /tmp/1g.back && echo identical
    mc stat ste-rw/k3s-ste-1-smoke-test | grep -i location
    mc rb --force ste-rw/k3s-ste-1-smoke-test; rm -f /tmp/1g.bin /tmp/1g.back
    ```
  - Expect: object round-trips, two lifecycle rules listed (`expiry`, `deletemarker`), `identical`, location `ste`. Upload/download rates logged (plan expectation 30-70 MB/s).

- [ ] **P7.6 UIs; DECIDE D10 if needed** `[together]` 🔎 OV-6
  - Do: user opens `https://argocd.ste.949x.net` (login via GitHub) and `https://s3-console.ste.949x.net` (login with the RW or root user). Agent: `kubectl -n aistor-objectstore get backendtlspolicy s3-console -o jsonpath='{.status}'`, `kubectl -n aistor-objectstore get httproute s3-console -o jsonpath='{.status.parents[0].conditions}'`.
  - Expect: both UIs load with the wildcard cert; route and policy Accepted. OV-6 answered.
  - If the Console returns 503 / "upstream connect error": D10: set `s3Service.exposeConsole: true` (Console on `https://s3.ste.949x.net:9443`) and `consoleRoute.enabled: false`, or keep port-forward only. With `exposeConsole`, the user adds TCP 9443 to the P1.4 firewall rule.

- [ ] **P7.7 Resilience** `[together]`
  - Do:
    1. `ssh $PI sudo reboot`; after 5 min: all Applications Healthy, `mc admin info ste` OK.
    2. User restarts the NAS from DSM. During the restart `mc ls ste-rw` hangs; after it: works again without a pod restart.
  - Expect: both recover on their own. Time to recovery logged.
  - If MinIO stays stuck after the NAS is back: `kubectl -n aistor-objectstore delete pod s3-pool-0-0`, log it as a follow-up.

- [ ] **P7.9 Tailscale-only access to Steg** `[user]` (D2)
  - Do: from a laptop on Tailscale only (off-LAN, mobile hotspot, Tailscale accepting subnet routes) run `curl -I https://s3.ste.949x.net:9000/minio/health/live` and `ssh niklas@10.97.10.101`. Optionally repeat with the Balzers clusters stopped to prove independence.
  - Expect: `HTTP/2 200` (or 200) from the health endpoint and an SSH login. If the route is missing, approve it (P0.7a step 3). Site Magic remains the primary path; this is the independent one.

- [ ] **P7.8 GATE Phase 7** `[together]`
  - Gate: [ ] TLS and health OK from Balzers (P7.2) · [ ] RW user works end to end (P7.5) · [ ] UIs reachable (P7.6) · [ ] reboot tests passed (P7.7) · [ ] Tailscale-only access works (P7.9).

---

## Phase 8: Hardening

- [ ] **P8.1 Unattended upgrades; DECIDE D7** `[agent]`
  - Do:
    ```bash
    ssh $PI 'printf "%s\n" "Unattended-Upgrade::Automatic-Reboot \"true\";" "Unattended-Upgrade::Automatic-Reboot-Time \"04:30\";" \
      | sudo tee /etc/apt/apt.conf.d/52unattended-upgrades-local && sudo unattended-upgrade --dry-run -d 2>&1 | tail -3 && \
      systemctl is-enabled unattended-upgrades apt-daily-upgrade.timer'
    ```
  - Expect: `enabled` twice; dry run lists only `-security` origins (Ubuntu default). D7 recorded.

- [ ] **P8.2 k3s state backup; DECIDE D6** `[together]`
  - Do:
    1. User (with `!`, admin alias `bal` on `s3.bal.949x.net`) creates the dedicated bucket and user (plan [State backup protection](k3s-ste-1.md#state-backup-protection)). Keys: `openssl rand -hex 10` / `openssl rand -base64 36 | tr -d '/+=' | head -c 40`, stored in Infisical `/minio-aistor-s3-bal/K3S_STE_1_STATE_BACKUP_ACCESS_KEY` and `K3S_STE_1_STATE_BACKUP_SECRET_KEY`.
       ```bash
       mc mb bal/k3s-ste-1-state-backup
       mc ilm rule import bal/k3s-ste-1-state-backup < misc/s3/60d-retention-policy.json
       mc admin policy create bal k3s-ste-1-state-backup misc/s3/k3s-ste-1-state-backup-policy.json
       mc admin user add bal "<K3S_STE_1_STATE_BACKUP_ACCESS_KEY>" "<K3S_STE_1_STATE_BACKUP_SECRET_KEY>"
       mc admin policy attach bal k3s-ste-1-state-backup --user "<K3S_STE_1_STATE_BACKUP_ACCESS_KEY>"
       ```
    2. User creates the age key pair on the laptop (never on the Pi):
       ```bash
       age-keygen -o ~/k3s-ste-1-backup.agekey    # prints "Public key: age1..."
       ```
       Store the file content in the password manager (item "k3s-ste-1 state backup age key") and in Infisical at `/k3s-ste-1-offline/K3S_STE_1_STATE_BACKUP_AGE_KEY` in the offline project from P0.7b. Then delete the local file. The agent writes the **public** key into the plan's State backup protection table (PR).
    3. Agent installs the tooling:
       ```bash
       ssh $PI 'command -v age >/dev/null || sudo apt-get install -y age; \
         curl -fsSLo /tmp/mc https://dl.min.io/client/mc/release/linux-arm64/mc && sudo install -m 0755 /tmp/mc /usr/local/bin/mc && \
         sudo install -m 0755 ~/k3s-ste-1/scripts/k3s-state-backup.sh /usr/local/sbin/k3s-state-backup && \
         sudo install -m 0644 ~/k3s-ste-1/systemd/k3s-state-backup.service ~/k3s-ste-1/systemd/k3s-state-backup.timer /etc/systemd/system/ && \
         sudo install -m 0600 /dev/null /etc/k3s-state-backup.env'
       ```
    4. User fills `/etc/k3s-state-backup.env` (`ssh -t $PI sudoedit /etc/k3s-state-backup.env`, format in the script header): the dedicated backup user's keys (not `GLOBAL_RW`) and `AGE_RECIPIENT=age1...`.
    5. Agent: `ssh $PI 'sudo systemctl daemon-reload && sudo systemctl enable --now k3s-state-backup.timer && sudo systemctl start k3s-state-backup.service && journalctl -u k3s-state-backup -n 5 --no-pager'`
  - Expect: `uploaded k3s-ste-1-state-<stamp>.tar.gz.age`; `mc ls bal/k3s-ste-1-state-backup/k3s-ste-1/` shows it; `systemctl list-timers k3s-state-backup.timer` shows the next run. `mc rm` with the backup user's keys fails (no delete permission).

- [ ] **P8.3 Backup readability check** `[agent]`
  - Do: user downloads the newest `.tar.gz.age` to `/tmp` and decrypts it on the laptop with the offline key (`age -d -i <key file> -o /tmp/k3s-state.tar.gz <file>`, key from the password manager, deleted again afterwards); agent: `tar -tzf /tmp/k3s-state.tar.gz | head` and `mkdir -p /tmp/k3s-restore-test && tar -xzf /tmp/k3s-state.tar.gz -C /tmp/k3s-restore-test server/db/state.db && sqlite3 /tmp/k3s-restore-test/server/db/state.db 'PRAGMA integrity_check'`; delete all test files.
  - Expect: `server/db/state.db`, `server/token`, `server/tls/...`, `server/cred/...`, `node/password` present; `ok`. `file <download>` shows `age encrypted file`, not gzip.

- [ ] **P8.4 DECIDE D9: NAS data protection** `[together]`
  - Context: no DSM snapshots (ext4). The ste S3 is a secondary target.
  - Options: none (default); MinIO bucket versioning on chosen buckets; Hyper Backup of `k8s-csi-driver-nfs` to a USB disk on the NAS.
  - Expect: decision recorded; if not "none", the setup steps are added here as P8.4a.

- [ ] **P8.5 Reminders and docs** `[together]`
  - Do: calendar reminder 30 days before the AIStor license expiry (P7.3) with the renewal steps (new JWT from SUBNET into `/minio-aistor-s3-ste/K3S_STE_1_AISTOR_LICENSE`; ESO refreshes within 1 h). Fill every OV answer into the plan. Set the plan status to "running".
  - Expect: reminder exists; no OV left open.

- [ ] **P8.6 GATE Phase 8 (done)** `[together]`
  - Gate: [ ] unattended upgrades on (P8.1) · [ ] state backup runs and is readable (P8.2, P8.3) · [ ] D9 decided (P8.4) · [ ] plan updated (P8.5).

---

## Day 2

### k3s upgrade

1. Merge the Renovate PR for `clusters/k3s-ste-1/k3s/k3s-version.yaml` only if the Kubernetes minor is supported by the Cilium version in use.
2. `ssh $PI sudo k3s-state-backup` (fresh backup).
3. `scp -r clusters/k3s-ste-1 $PI:~/ && ssh $PI 'sudo ~/k3s-ste-1/scripts/install-k3s.sh'` (the install script upgrades in place).
4. `kubectl get nodes` shows the new version; all Applications Healthy.

### Restore k3s state (Pi or SSD replaced)

1. Rebuild the OS as in P0.10 (static network-config directly), copy `clusters/k3s-ste-1/` to the Pi.
2. On the laptop: download the newest `k3s-ste-1-state-<stamp>.tar.gz.age` and decrypt it with the offline key: `age -d -i <key file> -o k3s-state.tar.gz k3s-ste-1-state-<stamp>.tar.gz.age`. Copy only the decrypted tarball to the Pi (`scp`), never the key.
3. Before installing k3s, on the Pi:
   ```bash
   sudo mkdir -p /var/lib/rancher/k3s /etc/rancher/node
   sudo tar -xzf k3s-state.tar.gz -C /var/lib/rancher/k3s server          # server/{db,token,tls,cred}
   sudo tar -xzf k3s-state.tar.gz -C /etc/rancher/node --strip-components=1 node/password
   sudo chmod 0600 /etc/rancher/node/password; shred -u k3s-state.tar.gz
   ```
   If the backup has no `node/password` (older archive): after k3s starts, `kubectl -n kube-system delete secret k3s-ste-1.node-password.k3s` so the node can register again.
4. Run `install-k3s.sh`. k3s starts with the old state, Cilium and Argo CD come back from it; Argo CD re-syncs from Git. MinIO data is on the NAS and is picked up by the retained PV.
5. If no state backup exists: fresh install following Phases 4-6; the PV is `Retain`, so re-bind the old NFS directory by hand (`kubectl get pv`, `claimRef`).

### Cilium Envoy fallback

Toggle `envoy.enabled: false` in `apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-helm-values.yaml` through a PR. Argo CD rolls the agent; the `cilium-envoy` DaemonSet is removed.

### Changing the network layout

Plan [Network](k3s-ste-1.md#network) table first, then every `grep -rn "10.97.10" apps clusters` hit, the netplan file on the Pi (`/etc/netplan/50-cloud-init.yaml`), the DSM NFS rule and IP, UniFi, and the Cloudflare records.

---

## Session log

Append one line per completed step, partial stop, decision or deviation. Newest at the bottom.

Format: `- YYYY-MM-DD · <step ID> · <done|partial|decision|deviation|follow-up> · <what happened>`

<!-- log starts below -->
- 2026-12-13 · P0.3 · partial · Repo files prepared on branch `feat/k3s-ste-1` (not committed). Render check: cilium-config identical for omni-local and zendo; argocd-apps differs only in the infra AppProject additions. Waiting for the user's review.
- 2026-12-13 · P0.3 · partial · Review fixes applied (no search domain, chart-default CNI paths, netplan `network:` wrapper + P0.12 order/rollback, networkd foreign-routes drop-in, age-encrypted state backup incl. node password with dedicated S3 user/policy, firewall/test alignment, console Service pinned, Renovate no-automerge for k3s/AIStor, subnet 10.97.10.0/24 confirmed). Render check re-run via `git archive main`: cilium-config identical, argocd-apps differs only in the infra AppProject. Still waiting for the user's review.
