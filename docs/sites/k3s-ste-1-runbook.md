# k3s-ste-1 runbook

Execution layer for the plan [`k3s-ste-1.md`](k3s-ste-1.md). The plan says what and why. This runbook says what happens next, who does it, how to check it, and where we are. It is the **single source of progress**.

## Current position

➡️ **Bring-up complete (2026-12-16). The cluster is operational and there are no open follow-ups. Next: PR for the doc branch, then [Day 2](#day-2). Closed by owner decision 2026-12-16, not performed: P7.1 (UniFi ARP check, Balzers LAN test); P7.5 remainder (lifecycle import, RW throughput); P7.7 (recovery tests); P7.9 (Tailscale failover test); P2.10 (NAS notifications).**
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
| `user` | Physical or console work: MacBook, USB stick, NAS, DSM UI, UniFi, Cloudflare, Infisical, GitHub, SUBNET. Give exact instructions, wait for the user to confirm, then check what you can |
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

Command conventions: `$NODE` is `niklas@k3s-ste-1.ste.949x.net` (from P3 on; `niklas@<dhcp-ip>` during Phase 0 in Balzers). `KUBECONFIG=~/.kube/k3s-ste-1.yaml`. Repo root is the working directory. The version helper used below:

```bash
ver() { awk -v app="$1" '$1==app":"{f=1;next} f&&/targetRevision:/{print $2; exit}' \
  apps/argocd-apps/settings/k3s-ste-1/k3s-ste-1-argocd-apps-helm-values.yaml; }
```

---

## Phase 0: In Balzers, before travel

Plan: [Decisions](k3s-ste-1.md#decisions). Repo, accounts, MacBook install and a dry run on the Balzers LAN (DHCP). Nothing at Steg is touched.

- [x] **P0.1 Review the plan** `[together]` (owner-confirmed OK 2026-12-16)
  - Do: walk the user through the plan's Decisions table, Risks and Out of scope, one block at a time.
  - Expect: each row accepted or corrected; corrections edited into the plan.

- [x] **P0.2 DECIDE D1, D3; check OV-10** `[together]` (owner-confirmed OK 2026-12-16) 🔎 OV-10
  - Do:
    1. D1: decided 2026-12-13 (subnet 10.97.10.0/24, gateway .1, NAS .3, node .101, LB pool .200-.220, Gateway .200, S3 .201; see the [network table](k3s-ste-1.md#network)). Only VLAN and DHCP range remain to confirm on site. If an IP changes: edit the plan table, then every file that repeats it (`grep -rn "10.97.10" apps clusters`).
    2. D3: decided 2026-12-13: admin user `niklas` with the owner's ed25519 key (imported by the installer in P0.11, ensured by `clusters/k3s-ste-1/scripts/bootstrap-host.sh`).
    3. OV-10: user runs `mc admin user info bal <GLOBAL_RW access key>` (alias for `s3.bal.949x.net`) and reads out the attached policy name only. That is the input for D8.
  - Expect: decisions recorded in the plan; `grep -rn "10.97.10" apps clusters` shows consistent values.

- [x] **P0.3 Review the repo changes** `[together]` (owner-confirmed OK 2026-12-16)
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
  - Expect: cilium-config identical for omni-local and zendo. argocd-apps differs only in the shared `infra` AppProject (`https://helm.min.io/` and the two aistor namespaces added). k3s-ste-1 renders 9 Applications: aistor-objectstore, aistor-operator, argocd, cert-manager, cilium, csi-driver-nfs, external-secrets, gateway-api-crds, tailscale-operator.
  - If not: fix before anything reaches `main`.

- [x] **P0.4 Infisical machine identity** `[user]` (done 2026-12-16, user-confirmed; verified 2026-12-16 by the agent: ClusterSecretStore `infisical-secret-store` Valid after the credentials were recreated, P5.3)
  - Do (Infisical UI, eu.infisical.com): Organization > Access Control > Identities > Create identity `k3s-ste-1`, auth method Universal Auth. Add it to project `homelab` with a read-only role on env `prod`. Create a client secret. Store client ID and secret in Infisical at `/infisical/K3S_STE_1_INFISICAL_CLIENT_ID` and `/infisical/K3S_STE_1_INFISICAL_CLIENT_SECRET`.
  - Expect: user confirms. Agent sees nothing secret.

- [x] **P0.5 Infisical S3 secrets** `[user]` (done 2026-12-16, user-confirmed; verified 2026-12-16 by the agent: ExternalSecret `aistor-objectstore/aistor-root-config` SecretSynced, P5.4)
  - Do: create folder `/minio-aistor-s3-ste` in project homelab, env prod, with:

    | Key | Value |
    | --- | --- |
    | `K3S_STE_1_ROOT_USER` | e.g. `ste-root` |
    | `K3S_STE_1_ROOT_PASSWORD` | `openssl rand -base64 36 \| tr -d '/+=' \| head -c 40` |
    | `GLOBAL_RW_ACCESS_KEY` | `openssl rand -hex 10` |
    | `GLOBAL_RW_SECRET_KEY` | `openssl rand -base64 36 \| tr -d '/+=' \| head -c 40` (URL-safe, used in `MC_HOST_*`) |
    | `K3S_STE_1_AISTOR_LICENSE` | filled in P0.6 |

  - Expect: user confirms the five keys exist (the license may still be empty).

- [x] **P0.6 AIStor Free license** `[user]` 🔎 OV-7 (part) (done 2026-12-16, user-confirmed; verified 2026-12-16 by the agent: ExternalSecret `aistor-operator/minio-license` SecretSynced, operator loaded the license, P5.4)
  - Do: sign up for AIStor Free at https://min.io/pricing (SUBNET account). Download the license file (a JWT). Paste its content into `/minio-aistor-s3-ste/K3S_STE_1_AISTOR_LICENSE`. Note the expiry date shown in SUBNET.
  - Expect: user confirms; expiry date logged.

- [x] **P0.7 GitHub OAuth app for Argo CD** `[user]` (done 2026-12-16, user-confirmed; verified 2026-12-16 by the agent: ExternalSecret `argocd/argocd-github-oauth-creds` SecretSynced, P5.4)
  - Do: GitHub > Settings > Developer settings > OAuth Apps > New. Name `Argo CD k3s-ste-1`, homepage `https://argocd.ste.949x.net`, callback `https://argocd.ste.949x.net/api/dex/callback`. Generate a client secret. Store in Infisical `/argocd/K3S_STE_1_GITHUB_OIDC_CLIENT_ID` and `/argocd/K3S_STE_1_GITHUB_OIDC_CLIENT_SECRET`.
  - Expect: user confirms.

- [x] **P0.7a Tailscale OAuth client and route** `[user]` (done 2026-12-16, user-confirmed; verified 2026-12-16 by the agent: ExternalSecret `tailscale-operator/operator-oauth-externalsecret` SecretSynced, Connector created, P5.4)
  - Context: D2 (corrected 2026-12-16): Steg advertises 10.97.0.0/16 from its own `tailscale-operator` (Connector `k3s-ste-1-local-networks-subnet-router`). omni-local and zendo advertise the same prefix in their values files, but the P7 check showed the k3s-ste-1 Connector is the primary router for it (omni-local's primary routes are only 10.96.10/30/210/211.0/24, zendo has none; most likely 10.97.0.0/16 was never approved for the Balzers Connectors). Traffic goes laptop to Tailscale to k3s-ste-1 directly. Tailscale keeps one primary router per prefix; the Balzers routers would be failover only if the owner approves the prefix for them (optional, undecided). The UniFi Site Magic mesh stays the site-to-site path.
  - Do (user):
    1. Tailscale admin console > Settings > OAuth clients: create a client for k3s-ste-1 with scopes **Devices Core**, **Auth Keys** and **Services** (all write) and tag `tag:k8s-operator` (same as the existing clusters' operator clients; compare ACL `tagOwners`).
    2. Store client ID and secret in Infisical (project `homelab`, env `prod`) at `/tailscale/K3S_STE_1_TS_OPERATOR_CLIENT_ID` and `/tailscale/K3S_STE_1_TS_OPERATOR_CLIENT_SECRET`.
    3. Route approval: either `autoApprovers` in the tailnet policy beforehand, `"routes": {"10.97.0.0/16": ["tag:k8s"]}`, or approve by hand after P6 (Machines > `k3s-ste-1-local-networks-subnet-router` > Edit route settings). Observed 2026-12-16: this Connector is the primary router for 10.97.0.0/16.
  - Expect: user confirms. Agent sees nothing secret. Do not merge branch `feat/tailscale-route-steg`.

- [x] **P0.7b Infisical offline project for the age key** `[user]` (done 2026-12-16)
  - Context: accepted 2026-12-13. The cluster identities read all of `homelab`/`prod`, so the backup age private key must live elsewhere.
  - Do (user): create a separate Infisical project (or environment) that no machine identity can read, with the key stored in env `prod`, folder `/` (key `K3S_STE_1_STATE_BACKUP_AGE_KEY`, written in P8.2).
  - Expect: user confirms the project exists and no machine identity has access.
  - Result 2026-12-16: project `k3s-ste-1-offline` exists. The user already generated the age key pair; the private key is stored there as `K3S_STE_1_STATE_BACKUP_AGE_KEY` (the agent never reads it). The recipient is a **post-quantum hybrid** (`age1pq1...`, ML-KEM), recorded in the plan's [State backup protection](k3s-ste-1.md#state-backup-protection) table. It needs **age >= 1.3** (encrypt on the node and decrypt on the laptop): Ubuntu 26.04 ships age 1.2.1, which fails with `pq plugin: couldn't start plugin: exec: "age-plugin-pq"`. Resolved 2026-12-16 (decision B, keep the PQ recipient): `bootstrap-host.sh` purges the apt `age` and installs the pinned GitHub release (`AGE_VERSION`, v1.4.0, SHA-256-checked) to `/usr/local/bin`.

- [x] **P0.8 ⚠️ UniFi DNS records** `[user]` (done 2026-12-15)
  - Do: UniFi Network > Settings > Policy Table > DNS records (the gateway 10.97.10.1 is the DHCP-provided resolver): `*.ste.949x.net` A 10.97.10.200, `s3.ste.949x.net` A 10.97.10.201, `nas.ste.949x.net` A 10.97.10.3, `k3s-ste-1.ste.949x.net` A 10.97.10.101 (values from D1). If UniFi rejects the wildcard, add `argocd.ste` and `s3-console.ste` → 10.97.10.200 instead.
  - Expect: `for h in x.ste s3.ste nas.ste k3s-ste-1.ste; do dig +short $h.949x.net; done` prints .200, .201, .3, .101 (run from a host that uses the UniFi resolver).

- [x] **P0.9 Prepare the MacBook on macOS, before the wipe** `[user]`
  - Do (on the MacBook, still on macOS):
    1. Backup: _placeholder: the inventory of what to keep from this MacBook is being done separately. Do not continue until it is finished and the backup is checked._
    2. Battery health: 347 cycles, capacity 87.4 % of design (read on Ubuntu with `upower` and `/sys/class/power_supply/BAT0/cycle_count`, 2026-12-14, P0.14). Also in the plan's Risks table.
    3. Sign out of iCloud: System Settings > [your name] > Sign Out. This also turns off Find My Mac; check that the Mac is gone from the Find My device list. Sign out of the App Store and Music too if used.
    4. Power on after an outage: Terminal (fish is fine):
       ```fish
       sudo nvram 'AutoBoot=%03'
       nvram AutoBoot                     # expect: AutoBoot	%03
       ```
       The setting lives in NVRAM and survives the OS wipe. Do not reset NVRAM later (Option-Command-P-R): that clears it.
    5. Ethernet dock: note the dock model (no MAC needed: netplan matches the USB NIC by driver, e.g. `r8152`). Check that macOS shows it under `networksetup -listallhardwareports`, which confirms the dock's Ethernet works.
  - Expect: backup done, signed out, `AutoBoot	%03`, dock model noted.

- [x] **P0.10 Create the Ubuntu installer stick** `[user]`
  - Do (on the laptop, fish shell). Download the newest 26.04.x server ISO and check it against Ubuntu's `SHA256SUMS`:
    ```fish
    mkdir -p ~/Downloads/ubuntu-26.04; and cd ~/Downloads/ubuntu-26.04
    set BASE https://releases.ubuntu.com/26.04
    curl -fsSLO $BASE/SHA256SUMS
    set ISO (grep -o 'ubuntu-26\.04[0-9.]*-live-server-amd64\.iso' SHA256SUMS)
    echo $ISO                                    # e.g. ubuntu-26.04.1-live-server-amd64.iso
    curl -fLO $BASE/$ISO
    grep $ISO SHA256SUMS | shasum -a 256 -c -    # expect: <iso>: OK
    ```
    Optional, signature of `SHA256SUMS`: `curl -fsSLO $BASE/SHA256SUMS.gpg; gpg --keyserver hkps://keyserver.ubuntu.com --recv-keys 843938DF228D22F7B3742BC0D94AA3F0EFE21092; gpg --verify SHA256SUMS.gpg SHA256SUMS` (expect "Good signature from Ubuntu CD Image Automatic Signing Key").
    Write it to a USB stick (all data on the stick is lost). Either balenaEtcher (select the ISO, the stick, Flash; it verifies the write), or:
    ```fish
    diskutil list external physical              # find the stick by size and name
    set DISK disk4                               # <-- the stick, double-check: NOT an internal disk
    diskutil unmountDisk /dev/$DISK
    sudo dd if=$ISO of=/dev/r$DISK bs=4m         # Ctrl-T shows progress
    sync; diskutil eject /dev/$DISK
    ```
    macOS may then say the disk is not readable: click Ignore or Eject.
  - Expect: `OK` from `shasum`; the stick is written and ejected.

- [x] **P0.11 ⚠️ Install Ubuntu Server on the MacBook** `[user]`
  - Context: wipes macOS for good. Needs: the charger, the USB-C Ethernet dock with a cable to the Balzers LAN, a USB keyboard (the internal keyboard needs the `applespi` driver, which may not load in the installer; the Touch Bar has no Esc/F-keys under Linux) and a USB-C hub or adapter for the keyboard and the stick.
  - Do:
    1. Power on and hold **Option (⌥)** until the boot picker appears. Choose **"EFI Boot"** (the USB stick). In GRUB pick "Try or Install Ubuntu Server". No Startup Security Utility change is needed (T1 Mac).
    2. Installer screens:
       - Language, keyboard: as preferred. Installer update: either is fine.
       - Type of install: **Ubuntu Server** (not minimized). "Search for third-party drivers": off.
       - Network: the dock's NIC (some `enx<mac>` interface; note the name) gets DHCPv4 from the Balzers LAN. Note the IP. Leave Wi-Fi unconfigured. Proxy: none. Mirror: default.
       - Storage: **Use an entire disk**, the 500 GB Apple NVMe (`nvme0n1`), **"Set up this disk as an LVM group" ON**, encryption (LUKS "Encrypt the LVM group") **OFF**. Do not confirm yet: on the storage summary screen select `ubuntu-lv` (mounted at `/`) and **Edit** it to size **100G** (format ext4, mount `/`). Leave the rest of `ubuntu-vg` (about 360 GB) unallocated.
         Check the size the installer proposes. Recent Subiquity versions default `ubuntu-lv` to roughly 100G or half the disk, so set 100G explicitly whatever it shows.
         Expect on the summary: `/boot/efi` about 1G, `/boot` about 2G, `ubuntu-vg` with `ubuntu-lv` 100G and the remainder free. Then confirm the destructive action.
         Why LVM: the free VG space is reserved for TopoLVM later (a future option, not deployed now; plan DECIDE D13). A plain ext4 root cannot be converted to LVM without repartitioning offline. Why no encryption: a LUKS passphrase at boot would block unattended reboots at a remote site.
       - Profile: your name `niklas`, server name **`k3s-ste-1`**, user name **`niklas`**, a strong password. Store it in the password manager as "k3s-ste-1 console niklas": it is needed for console login and for sudo until step 4.
       - Ubuntu Pro: skip.
       - SSH: tick **Install OpenSSH server**. Key, one of:
         - A (preferred): "Import SSH key" > from GitHub > your GitHub user name (the installer runs `ssh-import-id gh:<user>`). The fingerprints shown must include the admin key `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIveS+0VyQkUC+y/FECgIGPxphMoO+2/Khoy7vR4LzDn`. Leave "Allow password authentication over SSH" **off**.
         - B (no GitHub import): leave the import empty and tick "Allow password authentication over SSH" for now. After the first boot, from the laptop: `ssh-copy-id -i ~/.ssh/<admin key>.pub niklas@<dhcp-ip>`. `bootstrap-host.sh` (P0.14) adds the key if missing and turns password SSH off again.
       - Featured server snaps: select **none**.
    3. When the install is done: "Reboot Now", remove the stick when asked. The Mac boots Ubuntu from the NVMe on its own (it is the only OS). If it shows a folder with a question mark: hold Option and pick "EFI Boot" on the internal disk.
    4. Passwordless sudo for the agent (same as the earlier design, D3). From the laptop (fish), type the password once:
       ```fish
       ssh -t niklas@<dhcp-ip> 'echo "niklas ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/90-niklas >/dev/null && sudo chmod 0440 /etc/sudoers.d/90-niklas'
       ssh niklas@<dhcp-ip> 'sudo -n true && echo nopasswd-ok'
       ```
       The quoted part runs in bash on the node, so `&&` is fine there.
  - Expect: Ubuntu boots from the NVMe, SSH login with the key works, `nopasswd-ok`.
  - If not: no "EFI Boot" in the picker: re-write the stick (P0.10) or try another port/hub. No network in the installer: plug the adapter in before power-on; otherwise finish without network and use option B after fixing it on the console.

- [x] **P0.12 First login checks** `[agent]`
  - Do (`NODE=niklas@<dhcp-ip>` from P0.11):
    ```bash
    ssh $NODE 'lsb_release -ds; uname -rm; cat /sys/class/dmi/id/product_name; \
      lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS; cat /sys/class/nvme/nvme0/model; \
      ip -br link; ip -4 -br addr; ip route show default; ls /etc/netplan/; \
      timedatectl show -p NTPSynchronized --value; swapon --show'
    ssh $NODE 'sudo dmesg | grep -iE "r8152|cdc_ncm|ax88179|nvme|applesmc|brcmfmac" | tail -20'
    ssh $NODE 'sudo vgs; sudo lvs; df -h /'   # [agent] LVM check
    ```
  - Expect: Ubuntu 26.04.x LTS, kernel 7.x `x86_64`, `MacBookPro14,3`; `nvme0n1` about 500 GB with the EFI partition on `/boot/efi`, `/boot` (about 2G) and ext4 on `/` as `ubuntu-vg/ubuntu-lv` (LVM, 100G, see the LVM check below); an `enx<mac>` interface UP with the DHCP IP and the default route; NTP `yes`; swap `/swap.img` (removed in P0.14); the adapter driver in `dmesg` (likely `r8152`), no NVMe errors.
  - LVM check (`[agent]`): expect VG `ubuntu-vg` with VFree about 360G, one LV `ubuntu-lv` of 100G, and `/` about 98G size on `/dev/mapper/ubuntu--vg-ubuntu--lv`. If `ubuntu-lv` is larger and VFree is small, shrinking is possible later but is easier to fix by reinstalling now, before P0.14 onward.
  - If NTP is `no` after a few minutes: check that UDP 123 leaves the Balzers LAN; `bootstrap-host.sh` waits up to 5 minutes and stops otherwise.

- [x] **P0.13 Stable NIC name `lan0` (DHCP netplan)** `[agent]`
  - Context: from now on the NIC is `lan0` (match by kernel driver `r8152`/`r8153_ecm`/`ax88179_178a`, `set-name`), the name the Cilium values and `install-k3s.sh` use. The rename happens when the device appears, so it needs a reboot. Same NIC, so DHCP gives the same IP.
  - Never match on `name:` with `set-name:`: netplan writes `OriginalName=enx*` into the `.link`, which no longer matches once the NIC is `lan0`. The next `udevadm trigger` (a udev/systemd upgrade, also by unattended-upgrades) then lets the stock `73-usb-net-by-mac.link` rename it back to `enx<mac>` and the node loses its config and IP (happened on 2026-12-14, session log). `Driver=` matches on every re-trigger.
  - Do:
    ```bash
    scp -r clusters/k3s-ste-1 $NODE:~/
    ssh $NODE 'sudo bash -s' <<'SH'
    set -e
    mkdir -p -m 0700 /root/netplan-installer
    [ -n "$(ls -A /root/netplan-installer)" ] || cp -a /etc/netplan/. /root/netplan-installer/   # installer files, once
    rm -f /etc/netplan/*.yaml
    install -m 0600 /home/niklas/k3s-ste-1/netplan/50-k3s-ste-1-dhcp.yaml /etc/netplan/50-k3s-ste-1.yaml
    # cloud-init must not rewrite the network (harmless if cloud-init is disabled after the install)
    if [ -d /etc/cloud/cloud.cfg.d ]; then echo 'network: {config: disabled}' > /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg; fi
    if netplan generate; then echo netplan-ok; else
      rm -f /etc/netplan/50-k3s-ste-1.yaml; cp -a /root/netplan-installer/. /etc/netplan/; netplan generate; echo ROLLED-BACK; exit 1
    fi
    SH
    ssh $NODE 'sudo reboot'
    # wait for SSH, then:
    ssh $NODE 'ip -br link show lan0; ip -4 -br addr show lan0; ip route show default; resolvectl domain lan0; \
      sudo cat /run/systemd/network/10-netplan-lan0.link'
    # the rename must survive a udev re-trigger (detached: an SSH drop cannot kill it)
    ssh $NODE 'sudo systemd-run --unit=retrigger-test -p Type=oneshot -p RemainAfterExit=yes --no-block /bin/sh -c \
      "udevadm control --reload && udevadm trigger --action=add --subsystem-match=net && sleep 5 && ip -br link"'
    sleep 15; ssh $NODE 'journalctl -u retrigger-test -o cat | grep -E "lan0|enx"; sudo systemctl stop retrigger-test'
    ```
  - Expect: `netplan-ok`; the `.link` has `[Match] Driver=r8152 r8153_ecm ax88179_178a` (no `OriginalName=`); after the reboot `lan0` is UP with the same DHCP IP, the default route is via `lan0`, no search domain; after the re-trigger still `lan0`, no `enx...`.
  - If `ROLLED-BACK`: the installer config is back; fix the repo file and repeat.
  - If the node is unreachable after the reboot: on the console (USB keyboard, password from P0.11) run `ip -br link` (is the adapter still `enx...`? then the match did not apply: check its driver with `udevadm info /sys/class/net/enx* | grep ID_NET_DRIVER` against the netplan `driver:` list, and that the file is valid), restore with `sudo rm /etc/netplan/50-k3s-ste-1.yaml && sudo cp -a /root/netplan-installer/. /etc/netplan/ && sudo netplan apply`, fix the repo file, repeat.

- [x] **P0.14 Host bootstrap** `[agent]`
  - Context: [`bootstrap-host.sh`](../../clusters/k3s-ste-1/scripts/bootstrap-host.sh) replaces the former cloud-init user-data. It waits for NTP, pauses the apt timers, upgrades and installs the packages, writes the sysctl/journald/networkd/logind/sshd/modprobe drop-ins, masks the sleep targets, starts `mbpfan` and `upower` (power off at 10 % battery), removes swap, disables Wi-Fi, installs the `lan0-watchdog` script, service and timer, purges and masks ModemManager, purges the apt `age` and installs the pinned age release binary to `/usr/local/bin` (needed for the PQ backup recipient, P8.2), and re-enables the apt timers. Idempotent.
  - Run it in a transient systemd unit, never in the SSH session: the upgrade restarts udev/systemd and can briefly drop the network, and a dropped SSH session would kill the script halfway (2026-12-14). The script prints a `NOTE` when started outside a unit.
  - Do:
    ```bash
    scp -r clusters/k3s-ste-1 $NODE:~/        # refresh the copy
    run='sudo systemctl reset-failed bootstrap-host 2>/dev/null; sudo systemctl stop bootstrap-host 2>/dev/null; \
      sudo systemd-run --unit=bootstrap-host --property=Type=oneshot --property=RemainAfterExit=yes --no-block \
      /home/niklas/k3s-ste-1/scripts/bootstrap-host.sh'
    ssh $NODE "$run"
    # poll (reconnect if SSH drops) until ActiveState=active Result=success, or failed:
    ssh $NODE 'systemctl show -p ActiveState,Result bootstrap-host; journalctl -u bootstrap-host -n 20 -o cat'
    ssh $NODE 'journalctl -u bootstrap-host -o cat | sed -n "/==> summary/,\$p"'
    ssh $NODE 'sudo reboot'                   # new kernel, Wi-Fi blacklist, no swap file
    # wait for SSH. Second run must change nothing: "changes:  0", no "wrote"/"set" lines:
    ssh $NODE "$run"; # poll as above, then:
    ssh $NODE 'journalctl -u bootstrap-host -b -o cat | grep -E "^(wrote|set|removed) |^changes:"'
    ssh $NODE 'swapon --show; ls /swap.img; lsmod | grep -c brcmfmac; \
      systemctl is-active mbpfan upower apt-daily.timer apt-daily-upgrade.timer; \
      systemctl is-enabled sleep.target suspend.target hibernate.target; \
      systemd-analyze cat-config systemd/logind.conf | grep -E "^HandleLid"; \
      grep -E "^(UsePercentageForPolicy|Percentage(Low|Critical|Action)|CriticalPowerAction)=" /etc/UPower/UPower.conf; \
      upower -i $(upower -e | grep -m1 BAT) | grep -E "state|percentage|capacity|energy-full"; \
      cat /sys/class/power_supply/BAT0/cycle_count; sensors | grep -iE "package|fan|exhaust"; \
      sudo sshd -T | grep -E "^(passwordauthentication|permitrootlogin)"; hostname -f'
    ```
    Then the user, while the agent watches `ping` and `ssh $NODE uptime`:
    1. Close the lid for 2 minutes: the node stays reachable. **PASSED 2026-12-14:** lid closed 2.5 min, no suspend, node reachable, CPU 47-48 °C.
    2. Dock power cut (simulates a mains outage; the OWC dock needs its own power and loses it on every outage, wherever the charger is plugged in): pull the dock's power for about 5 minutes. Expected: the dock returns on USB 2 only, `lan0` stays missing, `lan0-watchdog` logs `lan0 unhealthy for 3xxs: rebooting` after 300 s and reboots, `lan0` is UP after the reboot. **PASSED 2026-12-14 (see below).** The earlier separate charger test is superseded.
    3. Optional (takes hours, can also be done at Steg later): let the battery run down under load until upower powers the node off at 10 %, then plug in the charger: `AutoBoot=%03` boots it again.
  - Expect: unit `Result=success`, journal ends with `bootstrap done`; second run `changes:  0 config files written` and no `wrote`/`set` lines; no swap, `/swap.img` gone, `brcmfmac` count 0; `active` four times; sleep targets `masked`; three `HandleLid...=ignore`; the five UPower keys as set; `passwordauthentication no`, `permitrootlogin no`; `hostname -f` prints `k3s-ste-1.ste.949x.net`; fan and CPU temperature readings present. Lid and dock power cut tests pass; `systemctl list-timers lan0-watchdog.timer` shows the timer, `systemctl is-enabled ModemManager` prints `masked`. Log the cycle count and capacity in P0.9 and the plan's Risks table (done: 347 cycles, 87.4 %).
  - **Dock power cut test: PASSED (2026-12-14).** Dock power pulled about 17:05. `Dec 14 17:10:19 lan0-watchdog[4607]: lan0 unhealthy for 310s: rebooting (reboot 1 of 3 per hour)`; reboot at 17:10:23, new boot 17:10:34; `lan0` UP after the reboot, reboot counter has one entry. Downtime about 6 min. Side finding: after the reboot Balzers DHCP handed out 10.96.20.188 instead of .189, because the DHCP server holds two leases for MAC `00:50:b6:ab:b2:11` from the earlier incident. Fix for the Balzers dry run: a UniFi fixed IP for that MAC (or note the current IP); at Steg the address is static, so this does not apply there.
  - **Recovery model (replaces the old "required layout").** The OWC dock needs its own power and loses it on every mains outage, wherever the charger is plugged in; at Steg the switch and UniFi gateway are down during a real outage too. What matters is unattended recovery when power returns: the dock comes back on USB 2 only, `lan0` stays missing, `lan0-watchdog` reboots after 300 s, `lan0` returns after the reboot. Longer outage: the MacBook runs on battery; at 10 % upower powers it off and `AutoBoot=%03` boots it when power returns. Optional hardening (open, plan D14): replace the dock with a bus-powered USB-C Ethernet adapter, e.g. the Lenovo ThinkPad adapter (r8152, already in the netplan driver list); the battery keeps it powered through outages and the hot-plug issue disappears.
  - **Original charger test (superseded by the dock power cut test above): FAILED (2026-12-14).** The charger was in the dock (PD passthrough to the MacBook). Unplugging it cut the dock's power: the NIC vanished from USB 3 (`usb 4-1.2 disconnect`). When power returned the dock re-enumerated on USB 2 only (bus 1); the Alpine Ridge Thunderbolt xHCI buses 004/006 stayed empty, the kernel logged `thunderbolt ... device links to tunneled native ports are missing!`, and `lan0` never came back, even after re-plugging the cable. Only a reboot restored it. Alpine Ridge (MacBookPro14,3) does not reliably re-establish USB 3 tunnels after a hot-plug or dock power loss on Linux, so the dock losing power needs a reboot, which the watchdog does.
  - **Mitigations (in `bootstrap-host.sh`):** (1) recovery model above (no layout requirement); (2) `lan0-watchdog.timer` (every 30 s, first run 2 min after boot) runs `/usr/local/sbin/lan0-watchdog.sh`: if `lan0` is missing, not `up` or has no IPv4 address for 300 s it logs (`journalctl -u lan0-watchdog`) and runs `systemctl reboot`; no reboot within 10 min of boot; at most 3 watchdog reboots per hour and 6 per 24 h (`/var/lib/lan0-watchdog/reboots`), after that it only logs, once per hour. It fails closed: if the reboot history cannot be written it logs `not writable: not rebooting`. If the host is still up 5 min after a requested reboot (a later timer run sees `/run/lan0-watchdog.requested`), it escalates to `systemctl reboot --force`, then `--force --force`. Dry run: `sudo env IFACE=doesnotexist DRYRUN=1 THRESHOLD=5 BOOT_GRACE=1 SINCE_FILE=/tmp/x REBOOTS_FILE=/tmp/y CAPPED_FILE=/tmp/z REQUESTED_FILE=/tmp/r /usr/local/sbin/lan0-watchdog.sh` prints `DRYRUN: would reboot`; with `REBOOTS_FILE=/proc/nope/reboots` it prints `not writable: not rebooting`; (3) ModemManager is purged and masked (it claimed `lan0` as a modem port in the journal).
  - If `applesmc`/`coretemp` do not load or `mbpfan` fails: stop and check `dmesg`; the SMC still runs the fans by itself, so this is not a blocker if the user accepts it.
  - If `upower` refuses `PowerOff` (`journalctl -u upower`): fallback is a small systemd timer that reads `/sys/class/power_supply/BAT0/{status,capacity}` and runs `systemctl poweroff` below 10 % while discharging (agree with the user first).

- [x] **P0.15 Dry run: k3s and Cilium** `[agent]` 🔎 OV-1, OV-9
  - Do (still on the Balzers DHCP IP):
    ```bash
    ssh $NODE 'sudo ~/k3s-ste-1/scripts/install-k3s.sh'
    ssh $NODE 'sudo cat /etc/rancher/k3s/k3s.yaml' | sed -e "s#127.0.0.1#<dhcp-ip>#" > ~/.kube/k3s-ste-1-dryrun.yaml
    export KUBECONFIG=~/.kube/k3s-ste-1-dryrun.yaml
    helm repo add cilium https://helm.cilium.io/ && helm repo update cilium
    helm template gateway-api-crds apps/gateway-api-crds/helm -n kube-system \
      -f apps/gateway-api-crds/settings/k3s-ste-1/k3s-ste-1-gateway-api-crds-helm-values.yaml \
      | kubectl apply --server-side --field-manager=argocd-controller -f -    # not helm install: release secret > 1 MiB (P0.15); Argo CD's SSA manager, so it adopts the fields cleanly
    helm upgrade --install cilium cilium/cilium --version "$(ver cilium)" -n kube-system \
      -f apps/cilium/settings/global-cilium-helm-values.yaml -f apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-helm-values.yaml
    kubectl -n kube-system rollout status ds/cilium --timeout=10m
    kubectl -n kube-system rollout status ds/cilium-envoy --timeout=10m
    kubectl get nodes -o wide                                    # Ready, INTERNAL-IP = DHCP IP
    ssh $NODE 'sudo ls /etc/cni/net.d/'                           # 05-cilium.conflist (OV-9)
    kubectl -n kube-system exec ds/cilium -- cilium-dbg status --brief
    kubectl -n kube-system exec ds/cilium -- cilium-dbg status | grep -E "KubeProxyReplacement|Encryption"
    sleep 300; kubectl -n kube-system get pods -l 'k8s-app in (cilium, cilium-envoy)'   # Running, RESTARTS 0
    ssh $NODE 'sudo dmesg | grep -iE "r8152|usb .*reset|link is (down|up)" | tail; sensors | grep -iE "package|fan"'
    ```
  - Expect: install script prints only `ok` lines; node Ready; `KubeProxyReplacement: True [lan0 ...]`; Encryption Wireguard; `cilium` and `cilium-envoy` Running with 0 restarts after 5 min; no USB resets or link flaps; temperatures normal. Record OV-1 (Cilium on 26.04 / kernel 7.x with `lan0`) and OV-9 (CNI path).
  - If the node stays NotReady: check where k3s's containerd looks for CNI config with `sudo grep -E 'bin_dirs?|conf_dir' /var/lib/rancher/k3s/agent/etc/containerd/config.toml`. With `flannel-backend: none` it should be unset or `/opt/cni/bin` + `/etc/cni/net.d`; if it differs, set `cni.binPath` / `cni.confPath` in the cilium instance values to match.
  - If Cilium does not list `lan0` as a device: check `ip -br link` and the `devices` value; stop and fix before travel.
  - If `cilium-envoy` crash-loops: read its logs, stop and agree with the user (options: `envoy.enabled: false`, see Day 2; or Ubuntu 24.04 as the plan's fallback).

- [x] **P0.16 DECIDE D11: get the values to `main`** `[together]`
  - Context: Argo CD tracks the default branch. The k3s-ste-1 values must be on `main` before P5.4. The change to existing clusters is only the `infra` AppProject addition (P0.3).
  - Do: once the user approves, commit (Conventional Commits, e.g. `feat(k3s-ste-1): add Steg site cluster and AIStor S3 target`), push, open a PR, merge. Confirm each push/merge.
  - Expect: PR merged; Argo CD on omni-local and zendo stays Synced (the AppProject change applies cleanly).

- [x] **P0.17 Reset the dry run and set the static Steg network** `[together]`
  - Do (agent, still in Balzers on the DHCP IP):
    ```bash
    ssh $NODE 'sudo ip link delete cilium_host; sudo ip link delete cilium_net; sudo ip link delete cilium_vxlan; \
      sudo sh -c "iptables-save | grep -iv cilium | iptables-restore; ip6tables-save | grep -iv cilium | ip6tables-restore"; \
      sudo /usr/local/bin/k3s-uninstall.sh'
    scp -r clusters/k3s-ste-1 $NODE:~/
    # Static Steg file in place of the DHCP one; validate it. The DHCP file in ~/k3s-ste-1/netplan/ is the rollback copy.
    ssh $NODE 'sudo bash -s' <<'SH'
    set -e
    install -m 0600 /home/niklas/k3s-ste-1/netplan/50-k3s-ste-1.yaml /etc/netplan/50-k3s-ste-1.yaml
    if netplan generate; then echo netplan-ok; else
      install -m 0600 /home/niklas/k3s-ste-1/netplan/50-k3s-ste-1-dhcp.yaml /etc/netplan/50-k3s-ste-1.yaml
      netplan generate; echo ROLLED-BACK; exit 1
    fi
    SH
    # Only after netplan-ok:
    ssh $NODE 'sudo shutdown -h now'
    ```
    Do **not** run `netplan apply` in Balzers: the static Steg address would cut the session. `netplan generate` only validates and writes the files for the next boot.
  - Expect: `netplan-ok`, then the MacBook powers off. k3s is gone; the OS, user, packages and host settings stay.
  - If `ROLLED-BACK`: the DHCP file is back in place; fix the repo file and repeat. Do not power off with a broken netplan.
  - Rollback later (back to DHCP, e.g. the Steg IPs change): `sudo install -m 0600 ~/k3s-ste-1/netplan/50-k3s-ste-1-dhcp.yaml /etc/netplan/50-k3s-ste-1.yaml && sudo netplan generate` before shutdown; without network, do the same on the console and add `sudo netplan apply`.

- [x] **P0.18 GATE Phase 0** `[together]` (owner-confirmed 2026-12-16)
  - Gate:
    - [x] D1, D2, D3 decided; repo changes reviewed and on `main` (P0.2, P0.3, P0.16)
    - [x] Infisical identity, S3 keys, license, Argo OAuth secrets, Tailscale OAuth keys, offline project exist (P0.4-P0.7b)
    - [x] DNS records resolve (P0.8)
    - [x] macOS prepared, `AutoBoot=%03` (P0.9); Ubuntu installed and bootstrapped, `lan0` stable (P0.11-P0.14)
    - [x] Dry run passed: node Ready, Cilium and envoy healthy on `lan0` (P0.15)
    - [x] MacBook powered off with the static netplan (P0.17)
  - Pack: MacBook, its USB-C charger (87 W) and cable, the USB-C Ethernet dock (a spare dock works if its driver is `r8152`, `r8153_ecm` or `ax88179_178a`, the netplan `driver:` list), a network cable, a USB keyboard and USB-C hub (console), optionally the installer stick.

---

## Phase 1: Steg network

Plan: [Network](k3s-ste-1.md#network). UniFi only.

- [x] **P1.1 Server network** `[user]` (done by the owner 2026-12-15)
  - Do: UniFi Network (Steg site) > Settings > Networks > New: name `Server`, gateway/subnet `10.97.10.1/24`, VLAN per D1, DHCP server on, range per D1 (default `10.97.10.21-10.97.10.99`), DNS: gateway.
  - Expect: network exists; the DHCP range excludes .1-.20, .100-.120 and .200-.220.

- [x] **P1.2 Switch ports** `[user]` (done by the owner 2026-12-15)
  - Do: put the ports for the node and the NAS on `Server` (native/untagged).
  - Expect: a laptop on that port gets an address from the range.

- [x] **P1.3 Fixed IPs** `[user]` (done by the owner 2026-12-15)
  - Do: fixed IP 10.97.10.3 for the NAS (by MAC, once it is connected in P2) and 10.97.10.101 for the node by the dock's MAC (read it from `ip -br link show lan0` on the node; it changes with the dock) (the node is static anyway; the reservation stops DHCP from handing out .101).
  - Expect: both visible under Client Devices once connected.

- [x] **P1.4 Site Magic and firewall** `[user]` (done 2026-12-15: Site Magic up, four zone-firewall policies created via the UniFi API)
  - Do: UniFi Site Manager > Site Magic: both sites connected and `Server` (10.97.10.0/24) included in the routed networks. The UniFi zone-based firewall puts the Server network in its own zone "Server" with isolation on, so Site Magic alone is not enough: traffic needs explicit policies on both consoles. Created via the UniFi API on 2026-12-15 (user approved), deliberately only for the node IP and only to the Balzers NAS:
    - Steg: `allow-steg-server-to-bal-s3` (Server 10.97.10.101 to Vpn group host-bal-nas 10.96.10.2, TCP 9000, index 10000) and `allow-steg-server-to-bal-icmp` (ICMP, index 10001).
    - Balzers: `allow-steg-server-to-nas-s3` (Vpn 10.97.10.101 to Server group host-nas 10.96.10.2, TCP 9000, index 10005) and `allow-steg-server-to-nas-icmp` (ICMP, index 10006). Balzers previously allowed only Steg Internal 10.97.20.0/24 sources, and `block-steg-to-internal` (Vpn to Internal, net-steg 10.97.0.0/16) blocks the rest.
    - Steg servers have no access to Balzers Internal.
    - Still to allow Balzers networks to `Server` as needed later: TCP 22 (SSH to the node), 80 (Gateway http-to-https redirect, tested in P4.4), 443 (Gateway), 5001 (DSM), 6443 (k3s API), 9000 (S3); add TCP 9443 only if D10 picks `s3Service.exposeConsole` (Console on 10.97.10.201:9443, P7.6).
  - Expect: Site Magic shows the tunnel up with 10.97.10.0/24 listed.

- [x] **P1.5 Routing check, both directions** `[together]` 🔎 OV-8 (part) (passed 2026-12-16; the 2026-12-15 failure was the UniFi zone-based firewall on both consoles, not Site Magic, fixed in P1.4)
  - Do: from a Balzers machine: `ping -c3 10.97.10.1` and `traceroute 10.97.10.1`. From a laptop on `Server`: `ping -c3 10.96.10.2`, `curl -sI https://s3.bal.949x.net:9000/minio/health/live`.
  - Result 2026-12-16 (from the node 10.97.10.101): `nc 10.96.10.2 9000` ok, `https://s3.bal.949x.net:9000/minio/health/live` 200, ping 10.96.10.2 ok.
  - Expect: replies both ways; the traceroute goes through the Site Magic tunnel, not the internet.
  - If not: check that the Site Magic network list includes both subnets and the firewall rules; nothing later works without this.

- [x] **P1.6 Tailscale route (D2, decided)** `[agent]` (owner confirmed 2026-12-16: Connector route 10.97.0.0/16 approved)
  - Context: decided 2026-12-13: k3s-ste-1 advertises 10.97.0.0/16 from its own Tailscale Connector (P0.7a, verified in P7.9) as the **primary** route, observed in P7 (corrected 2026-12-16): omni-local and zendo advertise the same prefix, but it was most likely never approved for them, so traffic goes laptop to Tailscale to k3s-ste-1 directly. Balzers would be failover only if the owner approves the prefix for them (optional). Branch `feat/tailscale-route-steg` is not merged. Nothing to do here.

- [x] **P1.7 GATE Phase 1** `[together]` (owner-checked OK 2026-12-16: DHCP range on `Server` excludes .200-.220)
  - Gate: [x] `Server` exists with the right DHCP range · [x] routing works both ways (P1.5).

---

## Phase 2: Synology DS213+ full wipe and setup

Plan: [Storage](k3s-ste-1.md#storage). The NAS may be fully wiped (owner decision). DSM 6.2 menu names are given; minor wording can differ.

- [x] **P2.1 Inventory before the wipe** `[user]` 🔎 OV-2 (part), OV-3 (part) (done 2026-12-15, DSM 6.2.4-25556 Update 9)
  - Do: connect the NAS to `Server`. Open `http://<nas-ip>:5000` (or find it with Synology Assistant / `find.synology.com`). Note: Control Panel > Info Center: model, DSM version and build. Storage Manager > HDD/SSD: model, capacity and health of each disk. Make sure nothing on it is still needed.
  - Expect: DSM version, disk models and sizes logged. The owner confirms the data can go.

- [x] **P2.2 ⚠️ Full wipe and fresh DSM** `[user]` 🔎 OV-2 (done 2026-12-15, DSM 6.2.4-25556 Update 9; OV-2 answered)
  - Do:
    1. Download the latest DSM 6.2.4 `.pat` for the **DS213+** from Synology's download centre (Archive). Note the build.
    2. If DSM is reachable: Control Panel > Update & Restore > System Reset (Reset tab) > **Erase all data**. Confirm with the admin password. The NAS reboots into "not installed".
    3. If DSM is not reachable (lost password): Mode 2 reset: press the reset button about 4 s until it beeps, release, press again within 10 s for about 4 s until it beeps three times. Mode 2 only reinstalls DSM and **keeps** the volumes: after step 4, delete the old volume and storage pool in Storage Manager.
    4. Install with Web Assistant (`find.synology.com`) using the manual `.pat` upload. Create a new admin account (not `admin`). Skip QuickConnect, skip recommended packages, skip auto-update.
  - Expect: DSM 6.2.4 running, no volume (or the old volume deleted). Record the exact DSM version as OV-2. Expected: no DSM 7 offer for this model.
  - If not: if the Web Assistant offers only "Reinstall" (keeps data), finish it, then delete the pool by hand (step 3).

- [x] **P2.3 SMART extended test** `[user]` 🔎 OV-3 (done 2026-12-16: both extended tests passed, "all good" per the owner; both disks are WD Red WD30EFRX, 3 TB CMR; attributes were not recorded)
  - Do: Storage Manager > HDD/SSD > each disk > Health Info > S.M.A.R.T. > **Extended test** (several hours for 3 TB; both can run at once). Afterwards note per disk: model, capacity, power-on hours (9), reallocated sectors (5), pending sectors (197), offline uncorrectable (198), UDMA CRC errors (199), test result.
  - Expect: both tests "Normal"; attributes logged as OV-3.

- [x] **P2.4 DECIDE D12: are the disks fit?** `[together]` (decided 2026-12-16: use both disks)
  - Do: compare P2.3 with D12's default threshold (replace on any reallocated/pending/uncorrectable sector or a failed test).
  - Expect: go with both disks, or the user replaces disks (then repeat P2.3 for the new ones).

- [x] **P2.5 Storage pool and volume** `[user]` (done 2026-12-16, RAID 1 ext4 `volume1`, 2.7 TB usable; both disks WD Red WD30EFRX, 3 TB CMR)
  - Do: Storage Manager > Storage Pool > Create: RAID type **RAID 1** (or SHR, same with two equal disks), both disks, run the disk check (optional, slow). Then Volume > Create on that pool, file system **ext4** (the only option on this model), all space. Name stays `volume1`.
  - Expect: `volume1` healthy, size logged. Agent: usable size 2.7 TB; AIStor `size` set to 2400Gi (done 2026-12-16). If it ever differs, update `size` in `apps/aistor/settings/k3s-ste-1/k3s-ste-1-aistor-objectstore-helm-values.yaml` (cosmetic, NFS does not enforce it) via the normal PR path.

- [x] **P2.6 Network and hardening** `[user]` (done 2026-12-15; the DSM firewall was left disabled by owner choice)
  - Do:
    - Control Panel > Network > Network Interface: static 10.97.10.3/24, gateway 10.97.10.1, DNS 10.97.10.1 (or keep DHCP with the P1.3 reservation). Server name `nas-ste`.
    - Regional Options > Time: NTP server `10.97.10.1` or `pool.ntp.org`.
    - Hardware & Power > HDD Hibernation: **never**. Power recovery: restart after power failure.
    - QuickConnect off; External Access > Router Configuration / UPnP off; no port forwards.
    - Security > Firewall: not enabled. The owner chose to keep the DSM firewall disabled (2026-12-15); the NFS rule limited to 10.97.10.101 and the UniFi zone policies are the access control.
    - Security > Account: auto block on; disable the built-in `admin` account.
    - File Services: turn off AFP and anything not needed.
  - Expect: from Balzers, `dig +short nas.ste.949x.net` prints 10.97.10.3 and DSM loads at `https://10.97.10.3:5001` (`nc -vz nas.ste.949x.net 5001`). Ping from Balzers is not a check here: the UniFi zone policies decide what reaches the NAS (the node pings the NAS in P3.2).

- [x] **P2.7 Shared folder** `[user]` (done 2026-12-16, share and sub-folder created; Everyone RW ACL set)
  - Do: Control Panel > Shared Folder > Create `k8s-csi-driver-nfs` on volume1, hide in Network Places, **recycle bin off**, no encryption. Then File Station: create the sub-folder `k8s-csi-driver-nfs/k3s-ste-1`.
  - Synology ACL: DSM shared folders use Synology ACLs. A uid without a DSM user (uid 1000) got EACCES even with POSIX 2775. Fix: File Station > `k8s-csi-driver-nfs` > Properties > Permission > add **Everyone: Allow Read & Write**, applied to the folder, sub-folders and files. Keep SMB access to this share off; the NFS rule (host 10.97.10.101 only) is the access control.
  - Expect: folder and sub-folder exist; uid 1000 can write.

- [x] **P2.8 NFS permission rule; DECIDE D4** `[user]` (done 2026-12-16, mount path `/volume1/k8s-csi-driver-nfs`; D4 decided: async off)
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

- [x] **P2.9 Enable NFS; DECIDE D5** `[user]` 🔎 OV-2 (v4.0 max; D5 re-decided 2026-12-16 → nfsvers=3, values changed)
  - Do: Control Panel > File Services > SMB/AFP/NFS tab (DSM 6.2) > NFS: **Enable NFS**, enable NFSv4 support. If there is a "Maximum NFS protocol" setting, pick the highest offered (NFSv4.1). Record which versions DSM offers.
  - Expect: OV-2 answered (highest NFS version). D5: if 4.1 is not offered, the agent changes `nfsvers=4.1` in `apps/csi-driver-nfs/settings/k3s-ste-1/k3s-ste-1-csi-driver-nfs-helm-values.yaml` to `nfsvers=4` (or `3`) before P6. Re-decided 2026-12-16: v4.0 idmapping breaks ownership (nobody, chown EINVAL), so `nfsvers=3`.

- [~] **P2.10 SMART schedule, notifications, config backup** `[user]` (closed by owner decision 2026-12-16, not performed; notifications were deferred by the owner on 2026-12-15, no test notification was received)
  - Do: Storage Manager > HDD/SSD > Test scheduling: quick test weekly, extended monthly. Control Panel > Notification: e-mail on disk/volume events. Control Panel > Update & Restore > Configuration Backup > Back up configuration: keep the `.dss` file off the NAS.
  - Expect: schedules visible; a test notification arrives.

- [x] **P2.11 GATE Phase 2** `[together]` (done 2026-12-16; P2.10 closed by owner decision, not performed)
  - Gate: [x] NAS wiped, DSM 6.2.4 fresh (P2.2) · [x] disks fit (P2.4) · [x] RAID 1 ext4 volume (P2.5; 2.7 TB usable) · [x] NFS rule and service on, version known (P2.8, P2.9) · [x] hardening done (P2.6; done 2026-12-15 with the firewall exception: DSM firewall left disabled by the owner, NFS rule limited to 10.97.10.101).

---

## Phase 3: Node on site

- [x] **P3.1 Connect and boot** `[user]` (done by the user 2026-12-15, node at Steg since P0.8; checked 2026-12-16: `lan0` UP at 10.97.10.101, MAC 00:50:b6:ab:b2:11, UniFi view not checked by the agent)
  - Do: place the MacBook on a hard surface with the hinge vents free (lid closed is fine, the lid switch is ignored). Dock in one USB-C port with the cable to a `Server` port, charger in another USB-C port. Connecting the charger powers it on (`AutoBoot=%03`); otherwise press the power button.
  - Expect: after about 1 min the node shows up in UniFi as 10.97.10.101 with the dock's MAC.
  - If not: check the switch port profile first. Then the console: open the lid, log in as `niklas` with the password from P0.11 (USB keyboard), `ip -br link` (adapter must be `lan0`) and `networkctl status lan0`; fix `/etc/netplan/50-k3s-ste-1.yaml` and run `sudo netplan apply`.

- [x] **P3.2 OS check** `[agent]` 🔎 OV-8 (part) (done 2026-12-16)
  - Do:
    ```bash
    ssh-keygen -R k3s-ste-1.ste.949x.net; ssh $NODE 'hostname -f; ip -4 -br addr show lan0; ip route | head -2; \
      timedatectl | grep synchronized; ping -c2 10.96.10.2; ping -c2 10.97.10.3; \
      resolvectl domain lan0; getent hosts github.com'
    ```
  - Expect: `k3s-ste-1.ste.949x.net`, `10.97.10.101/24`, default via 10.97.10.1, clock synchronized, both pings answer, no search domain on `lan0`, `github.com` resolves to a public IP (not 10.97.10.200).
  - If the gateway hands out a search domain (`ste.949x.net`) via DHCP or `resolvectl domain` shows one: remove it (UniFi network setting / netplan). See the plan, Network, "No DNS search domain".

- [x] **P3.3 NFS mount test** `[agent]` (done 2026-12-16: v3 mount of `/volume1/k8s-csi-driver-nfs/k3s-ste-1` OK, about 57 MB/s write with fsync, about 94 MB/s read, about 9 ms per small-file create, negotiated rsize/wsize 131072)
  - Do:
    ```bash
    ssh $NODE 'sudo mkdir -p /mnt/nfstest && sudo mount -t nfs -o nfsvers=3,hard 10.97.10.3:/volume1/k8s-csi-driver-nfs/k3s-ste-1 /mnt/nfstest && \
      sudo dd if=/dev/zero of=/mnt/nfstest/ddtest bs=1M count=1024 oflag=direct status=progress && \
      sudo dd if=/mnt/nfstest/ddtest of=/dev/null bs=1M iflag=direct status=progress && \
      sudo rm /mnt/nfstest/ddtest && sudo umount /mnt/nfstest'
    ```
    Use the NFS version from P2.9 (v3, D5).
  - Expect: mount works, write and read rates logged (baseline for S3 throughput).
  - If `access denied`: NFS rule IP or "mounted subfolders" setting. If `Protocol not supported`: check `nfsvers`.

- [x] **P3.4 GATE Phase 3** `[together]` (done 2026-12-16, user approved proceeding)
  - Gate: [x] node reachable by name from Balzers (P3.2) · [x] NFS read/write works (P3.3).

---

## Phase 4: k3s and Cilium

Plan: [k3s](k3s-ste-1.md#k3s), [Cilium](k3s-ste-1.md#cilium). Same commands as [`clusters/k3s-ste-1/README.md`](../../clusters/k3s-ste-1/README.md) steps 1-2.

- [x] **P4.1 Install k3s** `[agent]` (done 2026-12-16)
  - Do:
    ```bash
    scp -r clusters/k3s-ste-1 $NODE:~/ && ssh $NODE 'sudo ~/k3s-ste-1/scripts/install-k3s.sh'
    ```
  - Expect: every check `ok`, `[INFO] systemd: Starting k3s`, node listed as NotReady.
  - If a check fails: fix it (the script names it) and re-run; the script is idempotent.

- [x] **P4.2 Kubeconfig** `[agent]` (done 2026-12-16)
  - Do:
    ```bash
    ssh $NODE 'sudo cat /etc/rancher/k3s/k3s.yaml' \
      | sed -e 's#https://127.0.0.1:6443#https://k3s-ste-1.ste.949x.net:6443#' -e 's/: default$/: k3s-ste-1/' \
      > ~/.kube/k3s-ste-1.yaml && chmod 600 ~/.kube/k3s-ste-1.yaml
    export KUBECONFIG=~/.kube/k3s-ste-1.yaml; kubectl get nodes -o wide
    ```
  - Expect: `k3s-ste-1 NotReady control-plane ... v1.36.7+k3s1`, reached through the DNS name over Site Magic (certificate valid thanks to `tls-san`).

- [x] **P4.3 Gateway API CRDs and Cilium** `[agent]` 🔎 OV-1, OV-9 (done 2026-12-16)
  - Do: README step 2, first two commands (gateway-api-crds, cilium), then:
    ```bash
    kubectl -n kube-system rollout status ds/cilium --timeout=10m
    kubectl -n kube-system rollout status ds/cilium-envoy --timeout=10m
    kubectl get nodes
    kubectl -n kube-system exec ds/cilium -- cilium-dbg status --brief
    kubectl -n kube-system exec ds/cilium -- cilium-dbg status | grep -E "KubeProxyReplacement|Encryption|Host Routing"
    ssh $NODE 'sudo ls /etc/cni/net.d/'                                     # 05-cilium.conflist (OV-9)
    kubectl run dnstest --rm -i --restart=Never --image=busybox:1.37 -- nslookup github.com
    ```
  - Expect: node Ready; KubeProxyReplacement True on `lan0`; Encryption Wireguard; `cilium-envoy` Running with 0 restarts (as in the dry run); `nslookup github.com` from the pod returns a public IP, **not** 10.97.10.200. Confirm OV-1 and OV-9.
  - If `github.com` resolves to 10.97.10.200: a search domain reached the pods (`kubectl run ... -- cat /etc/resolv.conf` shows `search ... ste.949x.net`). Remove it from the node (P3.2) and restart CoreDNS; ESO, Argo CD and cert-manager fail until this is fixed.
  - If envoy fails here but passed in P0.15: same handling as P0.15.

- [x] **P4.4 Cilium config and L2 check** `[agent]` (done 2026-12-16)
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
  - Expect: pool with 21 IPs; Gateway PROGRAMMED (TLS listener waits for its cert until cert-manager runs in P6); Service EXTERNAL-IP 10.97.10.200; a lease `cilium-l2announce-kube-system.cilium-gateway-internal-gateway` held by `k3s-ste-1`; `curl` returns `301` to https (the redirect route).
  - If no answer from Balzers: on the node `ip neigh` / UniFi ARP table for .200; check `devices`, the policy `interfaces`, and that .200 is outside the DHCP range.

- [x] **P4.5 GATE Phase 4** `[together]` (signed off by the owner 2026-12-16)
  - Gate: [x] node Ready (P4.3) · [x] Envoy healthy or fallback applied (P4.3) · [x] L2 IP .200 reachable from Balzers (P4.4). Checks met 2026-12-16; gate review with the user pending.

---

## Phase 5: External Secrets and Argo CD

Order as in the other clusters' READMEs: ESO without values, bootstrap secret, ESO with values, Argo CD, argocd-init. Requires P0.16 (values on `main`).

- [x] **P5.1 ESO without values** `[agent]` (done 2026-12-16, chart 2.15.0)
  - Do: README step 3, first command.
  - Expect: `external-secrets` pods Running; CRDs present (`kubectl get crd | grep external-secrets.io`).

- [x] **P5.2 Infisical bootstrap secret** `[user]` (done 2026-12-16, keys `clientId`, `clientSecret` present and non-empty)
  - Do: run README step 3's `kubectl create secret generic infisical-auth-credentials ...` with `!`, with an Infisical CLI session that can read `/infisical` (same login as `just generate`).
  - Expect: agent sees `kubectl -n external-secrets get secret infisical-auth-credentials` (names only).

- [x] **P5.3 ESO with values** `[agent]` (done 2026-12-16 on the second try, after the credentials were recreated; first try FAIL, Infisical login 401, see session log)
  - Do: README step 3, last command. Then `kubectl get clustersecretstore infisical-secret-store`.
  - Expect: `READY True`, status `Valid`.
  - If not: wrong identity credentials or project access (P0.4); `kubectl describe clustersecretstore infisical-secret-store`.

- [x] **P5.4 Argo CD** `[agent]` (done 2026-12-16, chart 10.18.3, Argo CD v3.6.2)
  - Do: README step 4.
  - Expect: `kubectl -n argocd get applications` lists argocd-apps, then the 9 apps. The `cilium` app syncs without restarting the Cilium pods (`kubectl -n kube-system get pods -l k8s-app=cilium` age unchanged).
  - If `argocd-apps` is stuck with "app path does not exist": the values are not on `main` yet (P0.16).

- [x] **P5.5 GATE Phase 5** `[together]` (signed off by the owner 2026-12-16)
  - Gate: [x] ClusterSecretStore ready (P5.3) · [x] Argo CD manages itself and shows all 9 apps (P5.4).

---

## Phase 6: Apps sync

- [x] **P6.1 All apps synced** `[agent]` (done 2026-12-16: all 10 Synced/Healthy)
  - Do: `kubectl -n argocd get applications -w` until done (allow 10-15 min).
  - Expect: all Synced/Healthy. `aistor-objectstore` may retry until the operator's CRD exists (by design).
  - If one stays OutOfSync: `kubectl -n argocd get application <app> -o jsonpath='{.status.conditions}'`.

- [x] **P6.2 Certificates** `[agent]` (done 2026-12-16: both READY True)
  - Do: `kubectl get certificate -A`.
  - Expect: `kube-system/ste-949x-net-tls` and `aistor-objectstore/s3-ste-949x-net-tls` READY True (DNS-01 takes 1-3 min).
  - If not: `kubectl get challenges -A`, `kubectl -n cert-manager logs deploy/cert-manager | tail`; check the `cloudflare-api-token` ExternalSecret.

- [x] **P6.3 AIStor operator and license** `[agent]` 🔎 OV-7 (done 2026-12-16: plan FREE, no expiry)
  - Do:
    ```bash
    kubectl -n aistor-operator get externalsecret minio-license      # SecretSynced
    kubectl -n aistor-operator get pods
    kubectl -n aistor-operator logs deploy/object-store-operator | grep -i licen | tail -5
    ```
  - Expect: secret synced, operator pods Running, no license errors. Later (P7.3) `mc license info ste` shows the plan and expiry. Record as OV-7.

- [x] **P6.4 Object store** `[agent]` 🔎 OV-4 (done 2026-12-16)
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

- [x] **P6.5 GATE Phase 6** `[together]` (signed off by the owner 2026-12-16)
  - Gate: [x] all Applications Synced/Healthy (P6.1) · [x] both certs issued (P6.2) · [x] license accepted (P6.3) · [x] MinIO pod Running on NFS (P6.4).

---

## Phase 7: Verification

Run from a machine at **Balzers** unless noted, to prove the mesh path.

- [~] **P7.1 L2 IPs from Balzers** `[agent]` 🔎 OV-8 (closed by owner decision 2026-12-16, not performed from the Balzers LAN; ports were open via Tailscale, the UniFi ARP check and the Balzers LAN test were not done)
  - Do: `kubectl -n aistor-objectstore get svc s3-ste` (EXTERNAL-IP 10.97.10.201); `nc -vz 10.97.10.201 9000`; `nc -vz 10.97.10.200 443`; user checks the UniFi ARP/client list shows .200 and .201 with the node's MAC (`ip -br link show lan0`).
  - Expect: both ports open from Balzers. OV-8 answered.

- [x] **P7.2 TLS on s3.ste.949x.net:9000** `[agent]` 🔎 OV-5 (done 2026-12-16)
  - Do:
    ```bash
    openssl s_client -connect s3.ste.949x.net:9000 -servername s3.ste.949x.net </dev/null 2>/dev/null \
      | openssl x509 -noout -subject -issuer -enddate
    curl -sS -o /dev/null -w '%{http_code}\n' https://s3.ste.949x.net:9000/minio/health/live
    ```
  - Expect: subject `CN=s3.ste.949x.net`, issuer Let's Encrypt, `200`. OV-5 answered.
  - If the operator's cluster-CA cert is served instead: stop and re-plan with the user (candidates: `certificates.disableAutoCert: true` with only the LE cert, and check how the operator then reaches MinIO).

- [x] **P7.3 `mc` admin alias** `[user]` (done 2026-12-16 by the agent: root keys read from the `aistor-root-config` Secret into `MC_HOST_ste`, never printed; AIStor `mc`, see P8.2 step 3)
  - Do (with `!`, values from Infisical):
    ```bash
    mc alias set ste https://s3.ste.949x.net:9000 "<K3S_STE_1_ROOT_USER>" "<K3S_STE_1_ROOT_PASSWORD>" --api S3v4 --path on
    mc admin info ste
    mc license info ste
    ```
  - Expect: 1 server, 1 drive online, region `ste`; license plan and expiry shown (OV-7, log the date).

- [x] **P7.4 Read/write user; DECIDE D8** `[together]` (done 2026-12-16 by the owner; D8: built-in `readwrite`, created manually)
  - Do: user, with `!`:
    ```bash
    mc admin user add ste <GLOBAL_RW_ACCESS_KEY> <GLOBAL_RW_SECRET_KEY>
    mc admin policy attach ste readwrite --user <GLOBAL_RW_ACCESS_KEY>
    ```
  - Expect: `mc admin user info ste <access key>` shows the policy. D8 recorded. Done with the AIStor `mc` (`https://dl.min.io/aistor/mc/release/<os-arch>/mc`) and session-only `MC_HOST_ste` / `MC_HOST_sterw` env aliases built from `infisical secrets get` (no `~/.mc/config.json`); `mc admin user info` showed `readwrite` enabled.

- [~] **P7.5 Buckets, objects, lifecycle, throughput** `[together]` (remainder closed by owner decision 2026-12-16, not performed: the owner tested `mc mb`, `pipe`, `cat`, `rb --force` as the RW user, all OK; the lifecycle rule import and the 1 GiB throughput test as the RW user were not run. The agent measured with the root user earlier: 500 MB through the LB from the node, 47.5 MB/s up and 75.1 MB/s down)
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

- [x] **P7.6 UIs; DECIDE D10 if needed** `[together]` 🔎 OV-6 (done 2026-12-16; UIs owner-confirmed 2026-12-16, D10 not needed)
  - Do: user opens `https://argocd.ste.949x.net` (login via GitHub) and `https://s3-console.ste.949x.net` (login with the RW or root user). Agent: `kubectl -n aistor-objectstore get backendtlspolicy s3-console -o jsonpath='{.status}'`, `kubectl -n aistor-objectstore get httproute s3-console -o jsonpath='{.status.parents[0].conditions}'`.
  - Expect: both UIs load with the wildcard cert; route and policy Accepted. OV-6 answered.
  - If the Console returns 503 / "upstream connect error": D10: set `s3Service.exposeConsole: true` (Console on `https://s3.ste.949x.net:9443`) and `consoleRoute.enabled: false`, or keep port-forward only. With `exposeConsole`, the user adds TCP 9443 to the P1.4 firewall rule.

- [~] **P7.7 Resilience** `[together]` (closed by owner decision 2026-12-16, not performed; not passed. Partial evidence: the dock power cut and `lan0-watchdog` reboot was tested on 2026-12-14 at Balzers, before k3s: reboot after 310 s, `lan0` recovered (P0.14). MinIO on NFS after a NAS restart or forced reboot is untested)
  - Do:
    1. `ssh $NODE sudo reboot`; after 5 min: all Applications Healthy, `mc admin info ste` OK.
    2. User restarts the NAS from DSM. During the restart `mc ls ste-rw` hangs; after it: works again without a pod restart.
    3. Dock power cut with MinIO on NFS (repeat of the P0.14 test, now with `hard` NFS mounts that can block a clean shutdown): user pulls the dock's power for about 5 minutes, then plugs it back in. `lan0-watchdog` reboots after 300 s; if the shutdown hangs on the NFS mount, it escalates to `systemctl reboot --force` 5 min later, then `--force --force`. Agent afterwards: `ssh $NODE 'journalctl -b -1 -u lan0-watchdog -o short-iso; journalctl -b -1 -n 50 -o short-iso'`.
  - Expect: all recover on their own. Time to recovery logged; for step 3 the node is back with all Applications Healthy and `mc admin info ste` OK, and the journal shows whether escalation was needed.
  - If MinIO stays stuck after the NAS is back: `kubectl -n aistor-objectstore delete pod s3-pool-0-0`, log it as a follow-up.

- [~] **P7.9 Tailscale-only access to Steg** `[user]` (D2) (closed by owner decision 2026-12-16, not performed as a separate test; the P7.2 health check and the P4 and P7 checks already ran over Tailscale to the k3s-ste-1 Connector, the failover test was not run)
  - Do: from a laptop on Tailscale only (off-LAN, mobile hotspot, Tailscale accepting subnet routes) run `curl -I https://s3.ste.949x.net:9000/minio/health/live` and `ssh niklas@10.97.10.101`. This goes through the k3s-ste-1 Connector (primary for 10.97.0.0/16, observed). Failover to the Balzers Connectors is only testable if the owner approves 10.97.0.0/16 for them (optional, undecided); then stop the k3s-ste-1 Connector and repeat.
  - Expect: `HTTP/2 200` (or 200) from the health endpoint and an SSH login. If the route is missing, approve it (P0.7a step 3).

- [x] **P7.8 GATE Phase 7** `[together]` (closed by owner decision 2026-12-16; not all checks passed, see below)
  - Gate: [x] TLS and health OK (P7.2; tested over Tailscale, not from the Balzers LAN) · [~] RW user works end to end (P7.5; `mb`, `pipe`, `cat`, `rb --force` OK; lifecycle import and RW throughput closed by owner decision 2026-12-16, not performed) · [x] UIs reachable (P7.6) · [~] reboot tests (P7.7) closed by owner decision 2026-12-16, not performed · [~] Tailscale-only access (P7.9) and L2 IPs from Balzers (P7.1) closed by owner decision 2026-12-16, not performed.
  - Accepted risk (owner, 2026-12-16): P7.7 was not run. Recovery of MinIO on NFS after a NAS restart or a forced node reboot is untested, and the dock power cut was only tested on 2026-12-14 before k3s was installed (no `hard` NFS mount involved).

---

## Phase 8: Hardening

- [x] **P8.1 Unattended upgrades; DECIDE D7** `[agent]` (done 2026-12-16)
  - Do:
    ```bash
    ssh $NODE 'printf "%s\n" "Unattended-Upgrade::Automatic-Reboot \"true\";" "Unattended-Upgrade::Automatic-Reboot-Time \"04:30\";" \
      | sudo tee /etc/apt/apt.conf.d/52unattended-upgrades-local && sudo unattended-upgrade --dry-run -d 2>&1 | tail -3 && \
      systemctl is-enabled unattended-upgrades apt-daily-upgrade.timer'
    ```
  - Expect: `enabled` twice; dry run lists only `-security` origins (Ubuntu default). D7 recorded.
  - Result 2026-12-16: `52unattended-upgrades-local` written; `enabled` twice; allowed origins are the Ubuntu defaults `o=Ubuntu,a=resolute` (release pocket, frozen after release), `resolute-security`, `UbuntuESMApps resolute-apps-security`, `UbuntuESM resolute-infra-security` (no `-updates`); dry run: no packages pending. D7 = default.

- [x] **P8.2 k3s state backup; DECIDE D6** `[together]` (done 2026-12-16)
  - Do:
    1. User (with `!`, admin alias `bal` on `s3.bal.949x.net`) creates the dedicated bucket and user (plan [State backup protection](k3s-ste-1.md#state-backup-protection)). Keys: `openssl rand -hex 10` / `openssl rand -base64 36 | tr -d '/+=' | head -c 40`, stored in Infisical `/minio-aistor-s3-bal/K3S_STE_1_STATE_BACKUP_ACCESS_KEY` and `K3S_STE_1_STATE_BACKUP_SECRET_KEY`.
       ```bash
       mc mb bal/k3s-ste-1-state-backup
       mc ilm rule import bal/k3s-ste-1-state-backup < misc/s3/60d-retention-policy.json
       mc admin policy create bal k3s-ste-1-state-backup misc/s3/k3s-ste-1-state-backup-policy.json
       mc admin user add bal "<K3S_STE_1_STATE_BACKUP_ACCESS_KEY>" "<K3S_STE_1_STATE_BACKUP_SECRET_KEY>"
       mc admin policy attach bal k3s-ste-1-state-backup --user "<K3S_STE_1_STATE_BACKUP_ACCESS_KEY>"
       ```
    2. User creates the age key pair on the laptop (never on the node):
       ```bash
       age-keygen -o ~/k3s-ste-1-backup.agekey    # prints "Public key: age1..."
       ```
       Store the file content in the password manager (item "k3s-ste-1 state backup age key") and in Infisical project `k3s-ste-1-offline` from P0.7b (env `prod`, folder `/`, key `K3S_STE_1_STATE_BACKUP_AGE_KEY`). Then delete the local file. The agent writes the **public** key into the plan's State backup protection table (PR). Done in P0.7b 2026-12-16: the key is a post-quantum hybrid (`age1pq1...`), so age >= 1.3 is needed on the laptop and on the node; the node gets it from `bootstrap-host.sh` (see P8.2 step 3).
    3. Agent installs the tooling:
       ```bash
       # age >= 1.3 (PQ recipient) comes from bootstrap-host.sh (P0.14), pinned release in /usr/local/bin; never the apt package (1.2.1).
       # mc: the community URL dl.min.io/client/mc/... returns 410 Gone (2026-12-16); use the AIStor mc build.
       ssh $NODE 'test "$(command -v age)" = /usr/local/bin/age && age --version && \
         curl -fsSLo /tmp/mc https://dl.min.io/aistor/mc/release/linux-amd64/mc && \
         echo "$(curl -fsSL https://dl.min.io/aistor/mc/release/linux-amd64/mc.sha256sum | cut -d" " -f1)  /tmp/mc" | sha256sum -c && sudo install -m 0755 /tmp/mc /usr/local/bin/mc && \
         sudo install -m 0755 ~/k3s-ste-1/scripts/k3s-state-backup.sh /usr/local/sbin/k3s-state-backup && \
         sudo install -m 0644 ~/k3s-ste-1/systemd/k3s-state-backup.service ~/k3s-ste-1/systemd/k3s-state-backup.timer /etc/systemd/system/ && \
         sudo install -m 0600 /dev/null /etc/k3s-state-backup.env'
       ```
    4. User fills `/etc/k3s-state-backup.env` (`ssh -t $NODE sudoedit /etc/k3s-state-backup.env`, format in the script header): the dedicated backup user's keys (not `GLOBAL_RW`) and `AGE_RECIPIENT=age1...`. Since 2026-12-16 the agent pre-fills the non-secret lines (`S3_ALIAS_URL`, `S3_TARGET`, `AGE_RECIPIENT` from the plan), root 0600; the user only appends `S3_ACCESS_KEY=` and `S3_SECRET_KEY=` straight from Infisical (`sudo tee -a`, values never on screen).
    5. Agent: `ssh $NODE 'sudo systemctl daemon-reload && sudo systemctl enable --now k3s-state-backup.timer && sudo systemctl start k3s-state-backup.service && journalctl -u k3s-state-backup -n 5 --no-pager'`
  - Expect: `uploaded k3s-ste-1-state-<stamp>.tar.gz.age`; `mc ls bal/k3s-ste-1-state-backup/k3s-ste-1/` shows it; `systemctl list-timers k3s-state-backup.timer` shows the next run. `mc rm` with the backup user's keys fails (no delete permission).
  - Result 2026-12-16: D6 = default (`s3.bal`, bucket `k3s-ste-1-state-backup`, dedicated user; steps 1 and 4 done by the owner). Env file has both key lines (`grep -c` = 2), `600 root:root`. Step 5: timer enabled, first run `Result=success`, journal `uploaded k3s-ste-1-state-20261216T093630Z.tar.gz.age to k3s-ste-1-state-backup/k3s-ste-1` (8.4 MiB in 448 ms). Next timer run Thu 2026-12-17 03:17:12 CET. As the backup user (session-only `MC_HOST_backup` from the env file in a root script, temp `MC_CONFIG_DIR`): `mc ls` shows the object, 8.4 MiB STANDARD; `mc stat`: `Content-Type: application/vnd.age`, `Expiration: 2027-02-16 (lifecycle-rule-id: expiry)`; `mc rm`: `Access Denied`, exit 1, object still listed. `mc ilm rule ls` as the backup user: `Access Denied` (the policy has no `GetLifecycleConfiguration`), but the `mc stat` expiration shows the `expiry` rule is active.

- [x] **P8.3 Backup readability check** `[agent]` (done 2026-12-16, run by the owner)
  - Do: user downloads the newest `.tar.gz.age` to `/tmp` and decrypts it on the laptop with the offline key (`age -d -i <key file> -o /tmp/k3s-state.tar.gz <file>`, key from the password manager, deleted again afterwards); agent: `tar -tzf /tmp/k3s-state.tar.gz | head` and `mkdir -p /tmp/k3s-restore-test && tar -xzf /tmp/k3s-state.tar.gz -C /tmp/k3s-restore-test server/db/state.db && sqlite3 /tmp/k3s-restore-test/server/db/state.db 'PRAGMA integrity_check'`; delete all test files.
  - Prepared 2026-12-16 (owner runs it on the laptop, fish): the backup user may `GetObject`, so it can download. The age key goes from Infisical to `age -i -` on stdin, never to disk; only the encrypted download and the decrypted archive land in a 0700 temp dir, removed at the end. `<HOMELAB_PROJECT_ID>` is the project holding `/minio-aistor-s3-bal`, `<OFFLINE_PROJECT_ID>` is `k3s-ste-1-offline`; the key is in env `prod`, folder `/`.
    ```fish
    set -x MC_HOST_bal "https://"(infisical secrets get --projectId=<HOMELAB_PROJECT_ID> --env=prod --path=/minio-aistor-s3-bal K3S_STE_1_STATE_BACKUP_ACCESS_KEY --plain)":"(infisical secrets get --projectId=<HOMELAB_PROJECT_ID> --env=prod --path=/minio-aistor-s3-bal K3S_STE_1_STATE_BACKUP_SECRET_KEY --plain)"@s3.bal.949x.net:9000"
    set d (mktemp -d)
    set obj (mc ls --json bal/k3s-ste-1-state-backup/k3s-ste-1/ | jq -r .key | sort | tail -1)
    mc cp bal/k3s-ste-1-state-backup/k3s-ste-1/$obj $d/
    head -1 $d/$obj
    infisical secrets get --projectId=<OFFLINE_PROJECT_ID> --env=prod --path=/ K3S_STE_1_STATE_BACKUP_AGE_KEY --plain | age -d -i - -o $d/k3s-state.tar.gz $d/$obj
    tar -tzf $d/k3s-state.tar.gz
    mkdir $d/restore; and tar -xzf $d/k3s-state.tar.gz -C $d/restore server/db/state.db
    sqlite3 $d/restore/server/db/state.db 'PRAGMA integrity_check'
    rm -rf $d; set -e MC_HOST_bal d obj
    ```
  - Expect: `server/db/state.db`, `server/token`, `server/tls/...`, `server/cred/...`, `node/password` present; `ok`. `head -1 <download>` prints `age-encryption.org/v1`, not gzip (macOS `file` only says `data`).
  - Result 2026-12-16: the owner restored the latest backup on the Mac: downloaded the object with the backup user's keys, decrypted it with the offline PQ age key piped from Infisical project `k3s-ste-1-offline` via `age -d -i -` (never on disk), `PRAGMA integrity_check` returned `ok`, temp files cleaned up.

- [x] **P8.4 DECIDE D9: NAS data protection** `[together]` (done 2026-12-16: none)
  - Context: no DSM snapshots (ext4). The ste S3 is a secondary target.
  - Options: none (default); MinIO bucket versioning on chosen buckets; Hyper Backup of `k8s-csi-driver-nfs` to a USB disk on the NAS.
  - Expect: decision recorded; if not "none", the setup steps are added here as P8.4a.
  - Result 2026-12-16: D9 = none. No extra copy of the MinIO data (no bucket versioning, no Hyper Backup): Steg is itself the off-site copy, the originals live at Balzers and on the clients. Revisit if a bucket ever holds data that exists only at Steg, then consider versioning or Object Lock for that bucket (the `readwrite` policy can delete versions).

- [x] **P8.5 Reminders and docs** `[together]` (done 2026-12-16; follow-ups open)
  - Do: no licence-expiry reminder: the AIStor Free licence has no expiry (OV-7, `mc license info`: Expiry N/A, no `exp` claim). If the licence is ever replaced (new JWT from SUBNET into `/minio-aistor-s3-ste/K3S_STE_1_AISTOR_LICENSE`; ESO refreshes within 1 h), re-check `mc license info ste` for an expiry and add a reminder then. Fill every OV answer into the plan. Set the plan status to "running".
  - Expect: licence expiry re-checked (none); no OV left open.
  - Result 2026-12-16: licence expiry none (OV-7); plan status set to "operational (2026-12-16)". No open follow-ups: P7.1, P7.5 remainder, P7.7, P7.9 and P2.10 were closed by owner decision 2026-12-16, not performed. OV-3 answered (WD Red WD30EFRX, 3 TB CMR).

- [x] **P8.6 GATE Phase 8 (done)** `[together]` (signed off by the owner 2026-12-16)
  - Gate: [x] unattended upgrades on (P8.1) · [x] state backup runs and is readable (P8.2, P8.3) · [x] D9 decided (P8.4) · [x] plan updated (P8.5).

---

## Day 2

### k3s upgrade

1. Merge the Renovate PR for `clusters/k3s-ste-1/k3s/k3s-version.yaml` only if the Kubernetes minor is supported by the Cilium version in use.
2. `ssh $NODE sudo k3s-state-backup` (fresh backup).
3. `scp -r clusters/k3s-ste-1 $NODE:~/ && ssh $NODE 'sudo ~/k3s-ste-1/scripts/install-k3s.sh'` (the install script upgrades in place).
4. `kubectl get nodes` shows the new version; all Applications Healthy.

### Restore k3s state (node or disk replaced)

1. Rebuild the OS as in P0.10-P0.14, but install the static `netplan/50-k3s-ste-1.yaml` in P0.13 (when on site), copy `clusters/k3s-ste-1/` to the node.
2. On the laptop: download the newest `k3s-ste-1-state-<stamp>.tar.gz.age` and decrypt it with the offline key: `age -d -i <key file> -o k3s-state.tar.gz k3s-ste-1-state-<stamp>.tar.gz.age`. Copy only the decrypted tarball to the node (`scp`), never the key.
3. Before installing k3s, on the node:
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

Plan [Network](k3s-ste-1.md#network) table first, then every `grep -rn "10.97.10" apps clusters` hit, the netplan file (`clusters/k3s-ste-1/netplan/50-k3s-ste-1.yaml`, installed as `/etc/netplan/50-k3s-ste-1.yaml`), the DSM NFS rule and IP, UniFi, and the UniFi DNS records.

### Replacing the USB Ethernet adapter

Netplan matches the USB NIC by kernel driver (`r8152`, `r8153_ecm`, `ax88179_178a`) and renames it to `lan0`. A dock with one of these drivers needs no netplan edit. This holds only while exactly one USB Ethernet NIC is attached. Never switch back to a name glob (`enx*`): with `set-name` it breaks on the next udev re-trigger (P0.13).

Before the swap, check the new dock's driver (on any Linux box, or on the node with both docks attached): `udevadm info /sys/class/net/enx* | grep ID_NET_DRIVER`. Another driver: add it to `driver:` in both `clusters/k3s-ste-1/netplan/*.yaml`, install the static file as in P0.13 and `sudo netplan generate` before the swap. Avoid `cdc_ncm`/`cdc_ether` (they also bind phones, modems and the MacBook's T1); if the dock only works with those, match on its `macaddress:` instead.
1. Shut down (`sudo shutdown -h now`), plug in the new dock, power on (the rename happens when the device appears, so a reboot is required).
2. Update the UniFi fixed IP (P1.3) to the new dock's MAC (`ip -br link show lan0`).
3. Check as in P3.2; `kubectl -n kube-system exec ds/cilium -- cilium-dbg status | grep KubeProxyReplacement` shows `lan0`.

### Battery check (every few months)

```bash
ssh $NODE 'upower -i $(upower -e | grep -m1 BAT) | grep -E "state|percentage|capacity|energy-full"; cat /sys/class/power_supply/BAT0/cycle_count'
```

Compare with the values logged in P0.14. The user checks the case: lid not closing flat, trackpad raised or a bulging bottom mean a swollen battery: power off and remove or replace it (plan, Risks).

---

## Session log

Append one line per completed step, partial stop, decision or deviation. Newest at the bottom.

Format: `- YYYY-MM-DD · <step ID> · <done|partial|decision|deviation|follow-up> · <what happened>`

<!-- log starts below -->
- 2026-12-13 · P0.3 · partial · Repo files prepared on branch `feat/k3s-ste-1` (not committed). Render check: cilium-config identical for omni-local and zendo; argocd-apps differs only in the infra AppProject additions. Waiting for the user's review.
- 2026-12-13 · P0.3 · partial · Review fixes applied (no search domain, chart-default CNI paths, netplan `network:` wrapper + P0.12 order/rollback, networkd foreign-routes drop-in, age-encrypted state backup incl. node password with dedicated S3 user/policy, firewall/test alignment, console Service pinned, Renovate no-automerge for k3s/AIStor, subnet 10.97.10.0/24 confirmed). Render check re-run via `git archive main`: cilium-config identical, argocd-apps differs only in the infra AppProject. Still waiting for the user's review.
- 2026-12-13 · P0.10 · deviation · First flash failed: the clock was wrong so cloud-init's apt failed, then `unattended-upgrades` ran a full upgrade; the USB SSD apparently dropped out (every command hit `Bus error`) and after a power cycle the rootfs looked damaged (hostname back to `ubuntu`, new DHCP IP, sshd refusing connections). Suspected cause: Argon ONE M.2 ASMedia bridge (`174c:1156`) dropout under load. Re-flashing with mitigations: no apt and no unattended upgrades at first boot (`user-data`), `usb-storage.quirks=174c:1156:u usbcore.autosuspend=-1` in `current/cmdline.txt`, controlled update after time sync with a `dmesg` watch, Argon fan daemon, I2C enabled.
- 2026-12-14 · P0.9 · decision · Hardware changed: the Raspberry Pi 4 is replaced by an old MacBook Pro 15" 2017 (MacBookPro14,3, i7-7820HQ, 16 GB, 500 GB NVMe, USB-C Ethernet dock, model noted in P0.9). Why: after the USB-SSD dropout of 2026-12-13 the Pi's rootfs was corrupted, and the Pi hardware then died. Phase 0 rewritten (old P0.9-P0.13 are now P0.9-P0.18): macOS pre-wipe with `AutoBoot=%03`, Ubuntu Server 26.04 amd64 from a USB stick, `scripts/bootstrap-host.sh` instead of cloud-init, netplan with the NIC renamed to `lan0` (DHCP in Balzers, static at Steg), Cilium `devices` and L2 policy on `lan0`. All Pi specifics (EEPROM, SD card, cmdline flags, Argon fan, UAS quirk, envoy VA-bits risk) removed. Lessons kept: no apt before NTP sync, controlled upgrade with the apt timers paused.
- 2026-12-14 · P0.11 · decision · Storage layout changed to LVM so TopoLVM can be added later: installer uses the entire disk with "Set up this disk as an LVM group" ON, encryption OFF (LUKS would block unattended reboots), `ubuntu-lv` (`/`) set to 100G, the rest of `ubuntu-vg` (about 360 GB) left unallocated for TopoLVM. TopoLVM itself is not deployed (plan D13, undecided). `bootstrap-host.sh` needs no change (it only removes `/swap.img`).
- 2026-12-14 · P0.12 · blocked · Precondition 1 failed: SSH key auth to niklas@10.96.20.189 is refused (`Permission denied (publickey,password)`; with the default agent the server also hit `Too many authentication failures`, because the agent holds 6 keys). The GitHub key import did not happen or the key is not on the node. No step run. User must run `ssh-copy-id -i ~/.ssh/main_ssh_key_ed25519.pub niklas@10.96.20.189`, then check passwordless sudo (`sudo -n true`).
- 2026-12-14 · P0.12 · done · Unblocked: SSH key added with `ssh-copy-id -f` (private key lives in the agent), passwordless sudo via `/etc/sudoers.d/90-niklas`, `~/.ssh/config` alias `k3s-ste-1` (HostName 10.96.20.189, User niklas, IdentitiesOnly). Checks as expected: Ubuntu 26.04.1 LTS, kernel 7.0.0-48-generic x86_64, MacBookPro14,3, nvme0n1 465.9G (APPLE SSD SM0512L), `ubuntu-lv` 100G, VFree 362.87g, `/` 98G (7.5G used), NIC `enx0050b6abb211` (MAC 00:50:b6:ab:b2:11, r8152) at 10.96.20.189, NTP yes, swap `/swap.img` 4G. `dmesg`: no NVMe errors, only `nvme: using unchecked data buffer`; brcmfmac firmware-not-found messages (Wi-Fi is blacklisted in P0.14).
- 2026-12-14 · P0.13 · done · DHCP netplan installed (`netplan-ok`), rebooted. After the reboot `lan0` UP, same MAC, same IP 10.96.20.189, default route via `lan0`, no search domain.
- 2026-12-14 · P0.14 · deviation · First `bootstrap-host.sh` run was interrupted: during the apt upgrade (systemd/udev/netplan packages, `Setting up udev` then `netplan-generator`) systemd re-executed at 15:54:39 and `lan0` was renamed back to `enx0050b6abb211` (`Interface name change detected`). The interface then fell to the dracut default network (`/run/systemd/network/zzzz-dracut-default.network`, `ClientIdentifier=mac`) and got 10.96.20.188 (metric 1024) instead of .189; SSH dropped, the script did not reach `bootstrap done` (last output `Setting up dmidecode`). The node was not rebooted since P0.13 (up since 15:53). Stopped at the deviation; not re-run yet. Host key at .188 is the same as for .189 (`ssh -o HostName=10.96.20.188 -o HostKeyAlias=10.96.20.189 k3s-ste-1`).
- 2026-12-14 · P0.13 · fix · Root cause of the P0.14 interruption: netplan `match: name: "enx*"` + `set-name: lan0` generates `10-netplan-lan0.link` with `[Match] OriginalName=enx*`, which udev compares with the current name. The udev upgrade restarted udevd at 15:54:40 and re-triggered net devices; the device was already `lan0`, so the netplan `.link` no longer matched and the stock `/usr/lib/systemd/network/73-usb-net-by-mac.link` (`Path=*-usb-*`, `NamePolicy=mac`) renamed it back to `enx0050b6abb211` (15:54:41). netplan docs: `set-name` is meant for unique properties (MAC, path); `driver` accepts a list of globs since 0.104 (installed: netplan.io 1.2). Fix: both netplan files now match `driver: ["r8152", "r8153_ecm", "ax88179_178a"]` (not cdc_ncm/cdc_ether: generic class drivers, could match phone tethering or the T1); the `.link` is now `[Match] Driver=r8152 r8153_ecm ax88179_178a`. Installed as `/etc/netplan/50-k3s-ste-1.yaml` (0600; the only file there, installer config in `/root/netplan-installer`, cloud-init network disabled, no `/etc/systemd/network` overrides; dracut's `zzzz-dracut-default.network` kept as a last-resort DHCP for unmatched NICs), old file kept as `/root/50-k3s-ste-1.yaml.enx-glob.bak`. Rebooted: `lan0` UP at .189. Tests, each in a detached `systemd-run` unit: `udevadm control --reload && udevadm trigger --action=add --subsystem-match=net` -> still `lan0`; `systemctl daemon-reexec` + `systemctl restart systemd-udevd` + trigger -> still `lan0`; `apt-get install --reinstall udev systemd` (replays the incident: Reexecuting, udevd restart) -> still `lan0` at .189, no rename in the journal. P0.13 re-done.
- 2026-12-14 · P0.14 · partial · `bootstrap-host.sh` re-run via `systemd-run --unit=bootstrap-host` (runbook P0.14 now uses this; the script prints a `NOTE` outside a unit and a `changes:` count). Run 1: `Result=success`, `bootstrap done`; apt had already finished in the interrupted run (0 upgraded, `dpkg --audit` clean), 5 changes (4 UPower keys, Wi-Fi blacklist + initramfs). Script fixes found on the way: Wi-Fi unload failed because `brcmfmac_wcc` holds `brcmfmac` (now unloads the vendor modules first; summary counted lines mentioning brcmfmac, now `^brcm`); `sshd -T` showed `passwordauthentication yes` because the installer's `50-cloud-init.conf` sorts before our `90-k3s-ste-1.conf` and sshd keeps the first value (drop-in renamed to `00-k3s-ste-1.conf`, old one removed, script now dies unless `sshd -T` shows `passwordauthentication no` and `permitrootlogin no`). Rebooted after run 1: `lan0` named correctly by the driver `.link`, but DHCP gave 10.96.20.188: the Balzers DHCP server holds two leases for this MAC (.188 for client-id `01:<mac>` taken by the dracut fallback during the incident, .189 for networkd's DUID) and after networkd's release at shutdown it handed the DUID client .188. Host side is fine; Balzers-only (Steg is static). Fix if it matters: UniFi fixed IP for 00:50:b6:ab:b2:11 or let the stale lease expire. Run 2 (after reboot): `changes: 0`, no `wrote`/`set` lines. Run 3 (sshd fix): `wrote 00-k3s-ste-1.conf`, `removed 90-k3s-ste-1.conf`; run 4: `changes: 0`. Password SSH refused (`Permission denied (publickey)`). Kernel unchanged (7.0.0-48-generic was already the newest; old 7.0.0-30 is autoremovable). `dmesg`: no NVMe or USB errors (only `nvme: using unchecked data buffer`). Final state: `mbpfan`/`upower` active; `applesmc`, `coretemp` loaded; fans 2161/1998 RPM, CPU about 49-50 °C; battery fully-charged 97.7 %, capacity 87.4 %, cycle count 347; UPower 25/15/10 % + `PowerOff`; no swap, `/swap.img` gone, fstab entry commented; 0 brcm modules (rfkill not installed, no wlan device left); three `HandleLid...=ignore`; sleep/suspend/hibernate/hybrid-sleep masked; apt timers and unattended-upgrades enabled. Resume: user lid and charger tests, log cycle count and capacity.
- 2026-12-14 · P0.14 · deviation · Charger test FAILED in the original layout (charger in the dock, PD passthrough to the MacBook). Unplugging the charger cut the dock's power: `usb 4-1.2 disconnect`, NIC gone from USB 3. On power return the dock enumerated on USB 2 only (bus 1); Alpine Ridge xHCI buses 004/006 stayed empty, kernel: `thunderbolt 0000:06:00.0 / 0000:7c:00.0: device links to tunneled native ports are missing!`; `lan0` did not return after re-plugging the cable. Reboot recovered it: up 1 min later, `lan0` UP at 10.96.20.189, `r8152 4-2.1` on the 5000M bus, `lan0: renamed from enx0050b6abb211`. ModemManager had claimed `lan0` as a modem port (journal).
- 2026-12-14 · P0.14 · fix · `bootstrap-host.sh` extended: `lan0-watchdog.sh` + service + timer (reboot after 300 s unhealthy; 10 min boot grace; max 3 reboots/h; env overrides `IFACE`, `DRYRUN`, `THRESHOLD`, `BOOT_GRACE`, `SINCE_FILE`, `REBOOTS_FILE`), ModemManager purged (only `libmm-glib0` depended on it, kept) and masked. Run via `bootstrap-host-5`: 6 changes (3 files, timer enabled, purge, mask), `bootstrap done`; repeat run `bootstrap-host-6`: `changes: 0`. Timer active (every 30 s); real run against `lan0` healthy (no state file, no log lines). Dry run with `IFACE=doesnotexist DRYRUN=1 THRESHOLD=5 BOOT_GRACE=1`: silent at t=0, `DRYRUN: would reboot: doesnotexist unhealthy for 6s` after 6 s; with `BOOT_GRACE=99999` it logs `not rebooting`. `ModemManager`: `masked`, package removed.
- 2026-12-14 · P0.14 · decision · The "required layout" (charger directly into the MacBook, dock powered by the MacBook) was wrong and is removed: the OWC dock needs its own power and loses it on every mains outage whatever the layout, and at Steg the switch and gateway are down then too. Recovery model instead: dock back on USB 2 only, `lan0` missing, `lan0-watchdog` reboots after 300 s, `lan0` returns; long outage: battery, upower off at 10 %, `AutoBoot=%03` boots on power return. Optional hardening recorded as plan D14 (undecided): bus-powered USB-C Ethernet adapter, e.g. Lenovo ThinkPad (r8152).
- 2026-12-14 · P0.14 · test · Simulated dock power cut: PASSED. Dock power pulled about 17:05; `Dec 14 17:10:19 lan0-watchdog[4607]: lan0 unhealthy for 310s: rebooting (reboot 1 of 3 per hour)`; reboot 17:10:23, new boot 17:10:34; `lan0` UP, reboot counter one entry; downtime about 6 min. The separate charger test is superseded.
- 2026-12-14 · P0.14 · finding · After the reboot the Balzers DHCP handed out 10.96.20.188 instead of .189: the DHCP server holds two leases for MAC `00:50:b6:ab:b2:11` from the earlier incident. Fix for the Balzers dry run: UniFi fixed IP for that MAC (not needed at Steg, static address). Current position set to P0.15.
- 2026-12-14 · P0.15 · deviation · `helm upgrade --install gateway-api-crds` failed: `Secret "sh.helm.release.v1.gateway-api-crds.v1" is invalid: data: Too long: may not be more than 1048576 bytes` (nothing applied). Cilium was installed before the CRDs existed, so the chart skipped the GatewayClass. Fix: CRDs rendered with `helm template ... | kubectl apply --server-side -f -` (10 CRDs), operator restarted, cilium `helm upgrade` re-run (rev 2): GatewayClass `cilium` Accepted=True. Runbook P0.15 and README step 2 now use `helm template | kubectl apply --server-side`.
- 2026-12-14 · P0.15 · finding · From this Mac, Homebrew `kubectl`/`helm` get `dial tcp 10.96.20.189:6443: connect: no route to host` while `nc`/`curl` to the same port work: macOS Local Network privacy blocks those binaries (not a node issue). Workaround: `ssh -f -N -L 16443:127.0.0.1:6443 k3s-ste-1` and `kubectl --server https://127.0.0.1:16443` / `helm --kube-apiserver https://127.0.0.1:16443` (127.0.0.1 is in the cert). Kubeconfig `~/.kube/k3s-ste-1-dryrun.yaml` keeps `server: https://10.96.20.189:6443`. Fix on the Mac: allow the terminal app under System Settings > Privacy & Security > Local Network.
- 2026-12-14 · P0.15 · done · Node at 10.96.20.189 (UniFi fixed IP), fresh boot. `install-k3s.sh` via `systemd-run --unit=install-k3s`: 8 `ok` lines, k3s v1.36.7+k3s1, `Result=success`. Cilium 1.20.5 (`ver cilium`). containerd config has no CNI dirs (defaults). Node `Ready`, INTERNAL-IP 10.96.20.189, kernel 7.0.0-48-generic, containerd 2.3.7-k3s1.36. `/etc/cni/net.d/05-cilium.conflist` (only file). `cilium-dbg status --brief`: `OK`; `KubeProxyReplacement: True [lan0 10.96.20.189 ... (Direct Routing)]`; `Encryption: Wireguard [NodeEncryption: Disabled, cilium_wg0 ...]`; `Routing: Tunnel [vxlan]`; `Devices: [lan0]`; `EnableL2Announcements: true`. After 7.5 min: cilium, cilium-envoy, cilium-operator, coredns, metrics-server, hubble-relay Running, 0 restarts. Pod `nslookup github.com` via 10.32.0.10: 74.161.79.192; pod `wget ifconfig.me` 80.248.194.53, HTTPS to github.com ok. `lan0` still UP at .189, SSH fine, `lan0-watchdog.timer` active, 0 `unhealthy` lines, no USB resets or link flaps after boot. `kubectl top node`: 254m CPU (3 %), 1035Mi (7 %); `free`: 1.7G used, 13.7G available. Package 52-72 °C, fans about 2000-2160 RPM. OV-1 and OV-9 confirmed (plan). k3s + Cilium left installed for P0.17.
- 2026-12-14 · P0.14 · done · Lid test PASSED (lid closed 2.5 min, no suspend, CPU 47-48 °C); battery 347 cycles, 87.4 % capacity (P0.9, plan Risks). P0.9-P0.12 ticked (done during the install), P0.1-P0.8 stay open (not confirmed).
- 2026-12-14 · P0.14 · fix · Review fixes in `bootstrap-host.sh`: `lan0-watchdog.sh` fails closed (state not writable or unreadable: log `not rebooting`, exit 0), caps 3 reboots/h and 6/24 h (history pruned to 24 h), capped state logged once per hour (`/run/lan0-watchdog.capped`), stdout only (no double logging), escalation to `systemctl reboot --force` and then `--force --force` when the host is still up 5 min after a requested reboot (`/run/lan0-watchdog.requested`), new overrides `ESCALATE_AFTER`, `CAPPED_FILE`, `REQUESTED_FILE`; no `cmd | grep -q` under pipefail; wait up to 10 min for running apt-daily jobs; timer restarted when its unit file changes. Run `bootstrap-host-7`: 1 change (`wrote /usr/local/sbin/lan0-watchdog.sh`), `bootstrap done`; `bootstrap-host-8`: `changes: 0`. Dry runs (`DRYRUN=1`, `IFACE=doesnotexist`, temp state paths): `REBOOTS_FILE=/proc/lan0-wd-test/reboots` -> `state ... not writable: not rebooting`; empty history -> `would reboot`; 3 in the last hour -> capped, logged once (second run silent); 6 in 24 h -> capped; 5 in 24 h -> `would reboot`; entry older than 24 h pruned; garbage lines ignored; request 400 s old at level 0/1 -> `would run systemctl reboot --force` / `--force --force`; request 10 s old -> silent. Real run on `lan0`: healthy, silent, no `/run` state; timer active. P7.7 step 3 added (dock power cut with MinIO on NFS).
- 2026-12-14 · D1 · decision · Steg NAS IP changed from 10.97.10.2 to 10.97.10.3 (user decision; 10.97.10.2 is not assigned to anything, its use by other devices is unknown). NAS stays in the server network 10.97.10.0/24. D1 updated; plan, README, runbook and csi-driver-nfs `server:` now use 10.97.10.3.
- 2026-12-14 · P0.16 · done · D11 decided: the k3s-ste-1 values are on `main` (PR #617, squash-merged 2026-12-14).
- 2026-12-14 · P0.17 · done · Reset: deleted `cilium_*` interfaces and `lxc*` veths, filtered cilium out of iptables/ip6tables, ran `k3s-uninstall.sh`, removed the leftover `/etc/cni/net.d/05-cilium.conflist` (and the empty `/etc/cni`). Checked: no `cilium_*` interfaces, 0 cilium lines in iptables, ip6tables and nft, `k3s` inactive, `lan0` still UP at 10.96.20.189, SSH fine. `clusters/k3s-ste-1` copied to `~/`; static `50-k3s-ste-1.yaml` installed as `/etc/netplan/50-k3s-ste-1.yaml` (0600), `netplan generate` printed `netplan-ok` (no apply). Generated `10-netplan-lan0.network`: `Address=10.97.10.101/24`, `Gateway=10.97.10.1` (default route), `DNS=10.97.10.1`, `DNS=1.1.1.1`; `.link`: `Driver=r8152 r8153_ecm ax88179_178a`, `Name=lan0`. Hostname `k3s-ste-1`, `/etc/hosts` fine, no `10.96.20` in `/etc`. `lan0-watchdog.timer` left enabled. Node powered off with `systemd-run --on-active=5 systemctl poweroff` (see next line).
- 2026-12-14 · P0.17 · note · Current position set to P1.1. P0.4-P0.8 (user account steps) are still open and needed before P5; P0.1-P0.3 unconfirmed; P0.18 gate stays open until they are done.
- 2026-12-15 · P0.8 · done · Node moved to Steg, reachable at 10.97.10.101. UniFi local DNS records created: `*.ste.949x.net` 10.97.10.200, `s3.ste.949x.net` 10.97.10.201, `nas.ste.949x.net` 10.97.10.3, `k3s-ste-1.ste.949x.net` 10.97.10.101. Cloudflare is used only by cert-manager (DNS-01).
- 2026-12-15 · P1.5 · partial · Node healthy at Steg. Route to Balzers 10.96.0.0/16 failed: ping 10.96.10.1 and s3.bal:9000 timed out, trace stops after 10.97.10.1. User reports Site Magic OK; recheck pending.
- 2026-12-15 · P2.1/P2.2 · done · NAS DS213+ (10.97.10.3) freshly installed: DSM 6.2.4-25556 Update 9. OV-2 answered.
- 2026-12-15 · P2.6 · deviation · Network, NTP, hibernation off, power recovery, QuickConnect/UPnP off, new admin, built-in admin disabled and AFP off done. The DSM firewall stays disabled by owner choice; the NFS rule is still limited to host 10.97.10.101, so the export rule plus the network are the only access control. P2.11 hardening gate accepted with this exception.
- 2026-12-15 · P2.9 · decision · NFS enabled; DSM 6.2.4 offers NFSv4 (4.0) at most, no 4.1. D5 decided: NFSv4.0. `nfsvers=4.1` changed to `nfsvers=4.0` in both StorageClasses of the k3s-ste-1 csi-driver-nfs values. OV-2 answered. D4 unchanged (async off).
- 2026-12-15 · P2.3 · partial · SMART extended tests running. P2.10 partly deferred: e-mail notifications left disabled by the owner. Current position set to P2.3, then P2.4 and P2.5.
- 2026-12-15 · P1.4/P1.5 · fix · Cause of the failed Steg to Balzers route: the UniFi zone-based firewall on both consoles, not Site Magic (OSPF routes both ways; Steg shares 10.97.10/20/40/50.0/24, Balzers shares 10.96.0/10/20/30/40/50.0/24). Steg: the Server network is its own isolated zone "Server" and had no Server to Vpn allow. Balzers: only Steg Internal 10.97.20.0/24 was allowed and `block-steg-to-internal` blocks the rest. Created via the UniFi API with user approval: Steg `allow-steg-server-to-bal-s3` (index 10000) and `allow-steg-server-to-bal-icmp` (10001); Balzers `allow-steg-server-to-nas-s3` (10005) and `allow-steg-server-to-nas-icmp` (10006); node IP 10.97.10.101 only, to the Balzers NAS 10.96.10.2 only.
- 2026-12-16 · P1.5 · done · Verified from the node: `nc 10.96.10.2 9000` ok, `https://s3.bal.949x.net:9000/minio/health/live` 200, ping 10.96.10.2 ok. OV-8 answered. The Steg server network is named `Server` in UniFi (docs said `ste-servers`); renamed in plan and runbook.
- 2026-12-16 · P2.3/P2.4 · done · SMART extended tests passed on both disks ("all good" per the owner). D12 decided: use both disks. OV-3 answered: SMART passed; disk models and attributes were not recorded.
- 2026-12-16 · P2.5-P2.8 · done · RAID 1 ext4 `volume1` created by the owner (usable size to be recorded). Share and sub-folder created; NFS rule created, mount path `/volume1/k8s-csi-driver-nfs` as expected. D4 decided: async off. DSM firewall stays disabled by owner choice (P2.6 text updated). Current position set to P3.3 (NFS test mount from the node), then P2.10 (deferred) and the P2.11 gate.
- 2026-12-16 · P2.9/D5 · decision · Re-decided NFSv3 (was 4.0): v4.0 on DSM 6.2.4 uses name-based idmapping, all files showed as 65534, chown failed with EINVAL, uid 1000 has no DSM user. v3 tested from the node: root chown/chmod, uid 1000 create/mkdir/rename/delete, setgid inherited, flock and POSIX locks via NLM. Both StorageClasses now `nfsvers=3,hard,noatime,nodiratime,rsize=131072,wsize=131072` (server caps at 131072), no `nolock`. OV-2 updated.
- 2026-12-16 · P2.7 · fix · Synology ACL: uid 1000 got EACCES even with POSIX 2775. Fixed with shared-folder permission "Everyone: Allow Read & Write" (folder, sub-folders, files). `k3s-ste-1` sub-folder created in File Station. Risk added: relies on the NFS rule and on keeping SMB off for this share.
- 2026-12-16 · P2.5 · done · Volume is RAID 1 ext4 `volume1`, 2.7 TB usable (disks about 3 TB each, not 2 TB). AIStor `size` changed 1800Gi to 2400Gi.
- 2026-12-16 · P3.3 · done · NFSv3 mount of `/volume1/k8s-csi-driver-nfs/k3s-ste-1` OK from the node: about 57 MB/s write with fsync, about 94 MB/s read, about 9 ms per small-file create, negotiated rsize/wsize 131072.
- 2026-12-16 · P2.11 · done · Phase 2 gate ticked (P2.10 deferred, notifications). Current position: P0.4-P0.7b, then P3.
- 2026-12-16 · P0.4-P0.7b · done · User confirmed the account steps (Infisical identity, S3 secrets, AIStor licence, GitHub OAuth app, Tailscale OAuth, offline project); the agent could not verify them (Infisical CLI has no session), verification is P5.3 and the ExternalSecrets sync. Age key pair generated by the user, private key in `k3s-ste-1-offline`; the public recipient is a PQ hybrid (`age1pq1...`) and is recorded in the plan. It needs age >= 1.3: node has Ubuntu's age 1.2.1 (fails: `age-plugin-pq` missing), local laptop has 1.4.0 (encrypt test ok); `bootstrap-host.sh` still installs `age` via apt and must change before P8.2.
- 2026-12-16 · D2 · correction · Tailscale routing assumption fixed in plan and runbook: omni-local and zendo (Balzers) already advertise 10.97.0.0/16, Tailscale uses one primary router per prefix (oldest-connected), so the Balzers Connectors stay primary (Tailscale to Balzers to Site Magic to Steg) and the k3s-ste-1 Connector is the failover when they are offline. Works either way. OAuth client scopes Devices Core, Auth Keys, Services (write), tag `tag:k8s-operator`; route approved by `autoApprovers` or by hand after P6.
- 2026-12-16 · P0.14/P8.2 · decision · Age for the PQ backup recipient, option B: keep the `age1pq1...` recipient and run age >= 1.3 on the node from the upstream release instead of Ubuntu's 1.2.1. `bootstrap-host.sh` no longer installs apt `age`; it purges it and installs `age` and `age-keygen` v1.4.0 (latest stable, 2026-12-01, native PQ recipients, no plugin) to `/usr/local/bin`, pinned by `AGE_VERSION` + `AGE_SHA256_AMD64` = `63d2f666efd5456eff86c956449ecb322f2b6eb6c5a5af4714ebb318650867cd` (linux-amd64 tarball; cross-checked against GitHub's release asset digest only; the Sigsum proof is not verified yet). Renovate: the `github-releases` regex manager now also reads `*.sh` (`VAR=value # renovate:github-releases depName=...`), no automerge for FiloSottile/age, checksum updated by hand. Runbook P8.2 step 3 now only checks `/usr/local/bin/age`. Run `bootstrap-host-9`: 2 changes (`purged apt package age`, `installed age v1.4.0`), plus 6 routine package upgrades (perl, patch, wget), no reboot required, `bootstrap done`; `bootstrap-host-10`: `changes: 0`. On the node: `command -v age` = `/usr/local/bin/age`, `v1.4.0`, also under a systemd unit; `echo test | age -r <plan recipient>` = 1664 bytes, exit 0. `/etc/k3s-state-backup.env` not created (P8). Static checks: `shellcheck` on `bootstrap-host.sh` and `k3s-state-backup.sh` reported no findings (exit 0) and `bash -n` passed on both (run 2026-12-16 after the run above).
- 2026-12-16 · P3.1 · done · Physical step done by the user on 2026-12-15 (node moved to Steg, P0.8). Checked from the node: `lan0` UP at 10.97.10.101, MAC 00:50:b6:ab:b2:11 (the dock). UniFi client view not checked by the agent.
- 2026-12-16 · P3.2 · done · SSH by name `niklas@k3s-ste-1.ste.949x.net` from Balzers (DNS 10.97.10.101; existing host key via `HostKeyAlias=10.96.20.189` instead of `ssh-keygen -R`). `hostname -f` = `k3s-ste-1.ste.949x.net`, `10.97.10.101/24` on `lan0`, default via 10.97.10.1, clock synchronized, ping 10.96.10.2 (about 4 ms) and 10.97.10.3 answer, `resolvectl domain lan0` empty, `github.com` = 20.250.119.67 (public).
- 2026-12-16 · P3.4 · done · Phase 3 gate ticked (P3.2, P3.3).
- 2026-12-16 · P4.1 · done · Leftovers before install: no cilium mounts, interfaces or iptables/nft rules, `/etc/cni` gone, `/var/lib/rancher` empty, only `/etc/rancher/node` left (kept). `clusters/k3s-ste-1` copied from `main` (150e085). `install-k3s.sh` over SSH: 8 `ok`, k3s v1.36.7+k3s1, `[INFO] systemd: Starting k3s`. Node registered NotReady with INTERNAL-IP 10.97.10.101 (no `node-ip` needed; `/etc/hosts` 127.0.1.1 did not matter).
- 2026-12-16 · P4.2 · done · `~/.kube/k3s-ste-1.yaml` (0600) points at `https://k3s-ste-1.ste.949x.net:6443`, context `k3s-ste-1`. Homebrew `kubectl` and `helm` reached the API directly (no SSH tunnel needed this time; the P0.15 Local Network block did not occur); certificate valid for the DNS name.
- 2026-12-16 · P4.3 · done · Gateway API CRDs: `helm template | kubectl apply --server-side --field-manager=argocd-controller`, 10 CRDs. Then Cilium 1.20.5 (`helm upgrade --install`, rev 1); `cilium` and `cilium-envoy` rolled out, node Ready about 100 s after k3s start. `cilium-dbg status --brief` OK; `KubeProxyReplacement: True [lan0 10.97.10.101 ... (Direct Routing)]`; `Encryption: Wireguard [NodeEncryption: Disabled, cilium_wg0 ...]`; `Routing: Tunnel [vxlan], Host: Legacy`; `Devices: [lan0]`; `EnableL2Announcements: true`; 30/30 controllers healthy. GatewayClass `cilium` Accepted=True (CRDs before Cilium, so no operator restart needed). `/etc/cni/net.d/05-cilium.conflist` only; cgroup2 at `/run/cilium/cgroupv2`. Pod `nslookup github.com` via 10.32.0.10 = 74.161.57.176 (public), pod resolv.conf search only `*.cluster.local`. Pod egress: public IP 80.248.207.156 (Steg WAN), HTTPS to github.com ok. All kube-system pods Running, 0 restarts. OV-1 and OV-9 re-confirmed (plan).
- 2026-12-16 · P4.4 · done · `cilium-config` rev 1. Pool `internal-lb-ip-pool` 21 IPs (20 available), `l2-announcement-policy`, Gateway `internal-gateway` PROGRAMMED True at 10.97.10.200, Service EXTERNAL-IP 10.97.10.200, lease `cilium-l2announce-kube-system.cilium-gateway-internal-gateway` held by `k3s-ste-1` (runbook text had a hyphen, fixed). From the Balzers Mac: `curl -sI -H 'Host: test.ste.949x.net' http://10.97.10.200/` = `301` to `https://test.ste.949x.net:443/` (`server: envoy`). Ping to .200 gets no reply (not an Expect item). `kubectl top node` 284m CPU, 1032Mi; `lan0` UP, `lan0-watchdog.timer` active, 0 unhealthy/link-down lines.
- 2026-12-16 · P4.5 · note · Gate checks met (node Ready, envoy 0 restarts, .200 reachable from Balzers). Current position set to P4.5 gate review, then P5.1.
- 2026-12-16 · P5.1 · done · External Secrets Operator chart 2.15.0 (`helm upgrade --install`, no values) in namespace `external-secrets`: 3 pods Running (controller, cert-controller, webhook), 25 `external-secrets.io` CRDs. `infisical-auth-credentials` not created (P5.2, user). Current position set to P5.2; P4.5 marked checks met, awaiting owner sign-off.
- 2026-12-16 · P5.2 · done · User created `infisical-auth-credentials` in `external-secrets` (08:16 UTC). Agent check (no values printed): keys `clientId` and `clientSecret` non-empty; client ID has UUID form (36 chars), client secret 64 hex chars, no whitespace, the two differ.
- 2026-12-16 · P5.3 · fail · `helm upgrade --install external-secrets` 2.15.0 with `global-external-secrets-helm-values.yaml --wait`: pods Running (no restarts), but the release went to rev 2 `failed` after the `--wait` timeout (`ClusterSecretStore//infisical-secret-store not ready`). Store: STATUS `InvalidProviderConfig`, READY False, `unable to create client`. Controller log: `failed to authenticate via universal auth ... POST https://eu.infisical.com/api/v1/auth/universal-auth/login [status-code=401] [message="Invalid credentials"]` (repeats with backoff). The login itself fails, before any project or role check, so the cause is the identity credentials, not project `homelab` membership or role. Likely: client secret revoked, expired or use-capped; client ID and secret from different identities; universal auth not set up on the identity; or a client-secret trusted-IP rule that excludes the Steg WAN. P5.4 not started. Current position set to P5.3 (blocked, user).
- 2026-12-16 · P5.2 · redo · User fixed the k3s-ste-1 machine identity credentials in Infisical and recreated `infisical-auth-credentials` (08:34 UTC). Agent check (no values printed): keys `clientId` and `clientSecret` non-empty.
- 2026-12-16 · P5.3 · done · After `kubectl rollout restart deploy/external-secrets` the store turned `Valid`/READY True (`store validated`, 08:35 UTC). `helm upgrade --install external-secrets` 2.15.0 with the values and `--wait`: rev 3 `deployed`. P0.4 verified (the suspect mark is cleared).
- 2026-12-16 · P5.4 · done · `argo-cd` 10.18.3 (Argo CD v3.6.2) and `argocd-init` installed. The first `argocd-apps` comparison failed because the repo server was not up yet (connection refused on 8081); a refresh fixed it. Within about 5 min all 10 Applications (argocd-apps and the 9 apps) were Synced/Healthy. The Cilium pod was not restarted (same pod, 0 restarts). ExternalSecrets SecretSynced: `argocd/argocd-github-oauth-creds`, `argocd/argocd-github-repo-creds`, `argocd/argocd-github-settings-repo-creds`, `aistor-objectstore/aistor-root-config`, `aistor-operator/minio-license`, `cert-manager/cloudflare-api-token`, `tailscale-operator/operator-oauth-externalsecret`. P0.5-P0.7a verified.
- 2026-12-16 · P6 pre-check · note · Read-only, not ticked: Certificates `kube-system/ste-949x-net-tls` and `aistor-objectstore/s3-ste-949x-net-tls` READY True (Let's Encrypt, DNS-01). `https://argocd.ste.949x.net` resolves to 10.97.10.200 and returns 200 with a valid `*.ste.949x.net` cert (expires 2027-03-16). PVC `data0-s3-pool-0-0` Bound 2400Gi on `nfs-csi-retain`, PV mount options include `nfsvers=3`. `s3-pool-0-0` 2/2 Running, ObjectStore `Initialized`/green. The pod carries label `s3-endpoint=s3-ste` and the `s3-ste` EndpointSlice lists it. `s3-ste` LB 10.97.10.201, `s3-console` port 9443. Operator: the license and TLS secret were briefly not found during startup (08:40), then cleared; the later "tiers not available with the current license" message is the Free plan limit. Tailscale Connector `ConnectorCreated` (10.97.0.0/16). Current position set to P5.5 gate review.
- 2026-12-16 · P4.5/P5.5 · done · Gates signed off by the owner. Owner also confirmed: Argo CD GitHub login works and shows all apps; Tailscale Connector `k3s-ste-1-local-networks-subnet-router` route 10.97.0.0/16 approved; `https://s3-console.ste.949x.net` loads.
- 2026-12-16 · P6.1 · done · All 10 Applications Synced/Healthy; all pods Running, 0 restarts.
- 2026-12-16 · P6.2 · done · `kube-system/ste-949x-net-tls` and `aistor-objectstore/s3-ste-949x-net-tls` READY True; all 7 ExternalSecrets SecretSynced.
- 2026-12-16 · P6.3 · done · `minio-license` SecretSynced (copied by the operator to `aistor-objectstore`), operator pods Running. One `No MinIO license found` at 08:40:29 during startup, none after; later "tiers not available with the current license" is the Free plan limit. Licence claims (no token printed): plan FREE, product AIStor, 1 node, 10 TiB cap, issued 2026-12-16 07:30:40 UTC, no `exp` claim. OV-7 answered (plan).
- 2026-12-16 · P6.4 · done · ObjectStore `s3` Initialized/green; `s3-pool-0-0` 2/2 Running; PVC `data0-s3-pool-0-0` Bound 2400Gi on `nfs-csi-retain` (Retain, `nfsvers=3,hard,noatime,nodiratime,rsize/wsize=131072`), mounted from `10.97.10.3:/volume1/k8s-csi-driver-nfs/k3s-ste-1/aistor-objectstore/data0-s3-pool-0-0/pvc-...`. Pod label `homelab.949x.net/s3-endpoint=s3-ste`, EndpointSlice `s3-ste` lists 10.31.0.145:9000. Service `s3-console` ClusterIP port 9443, `s3-ste` LB 10.97.10.201:9000. Console cert (port-forward, SNI `s3-console.aistor-objectstore.svc.cluster.local`): issuer `k3s-server-ca`, SANs include `s3-console.aistor-objectstore.svc.cluster.local`. OV-4 answered (plan).
- 2026-12-16 · P6.5 · note · Gate checks met; awaiting owner sign-off.
- 2026-12-16 · P7.1 · partial · From the laptop (off-LAN, Tailscale; traceroute: 100.74.99.98 = k3s-ste-1 Connector, then 10.97.10.101): `nc` 10.97.10.201:9000 and 10.97.10.200:443 succeeded; DNS `s3.ste` = .201, `argocd.ste`/`s3-console.ste` = .200. L2 leases `cilium-l2announce-aistor-objectstore.s3-ste` and `...internal-gateway` held by `k3s-ste-1`; `lan0` MAC 00:50:b6:ab:b2:11. Not done: a test from the Balzers LAN over Site Magic and the UniFi ARP check (owner). Finding (D2): in the laptop's Tailscale view the k3s-ste-1 Connector is the primary router for 10.97.0.0/16; omni-local's primary routes are only 10.96.10/30/210/211.0/24 and zendo has none, although both values files advertise 10.97.0.0/16. Either the Balzers routes are not approved or the Steg Connector won the primary. Owner to check in the Tailscale admin console.
- 2026-12-16 · P7.2 · done · `s3.ste.949x.net:9000` serves `CN=s3.ste.949x.net`, issuer Let's Encrypt YR1, notAfter 2027-03-16, SAN `s3.ste.949x.net`; same cert without SNI. `/minio/health/live` 200 and `/minio/health/ready` 200, curl verify 0. Tested over Tailscale (see P7.1). OV-5 answered (plan).
- 2026-12-16 · P7.3 · done · Run by the agent with the root keys wrapped (read from `aistor-root-config` into `MC_HOST_ste` inside a script, never printed; temp `MC_CONFIG_DIR`, all removed afterwards). The community `mc` download (`dl.min.io/client/mc/...`) returns 410 Gone; used AIStor `mc` RELEASE.2026-09-19T15-24-59Z from `dl.min.io/aistor/mc/release/<os-arch>/mc`, sha256 checked against the published `.sha256sum`. `mc admin info ste`: Online, 1 server, Drives 1/1, 1 pool, 2.7 TiB, server version 2026-09-19T17:05:25Z; site region `ste`. `mc license info ste`: Plan FREE, capacity limit 10 TiB, issued 2026-12-16 07:30:40 GMT, Expiry N/A, 1 node. No users exist yet. OV-7 expiry: none (no renewal reminder date; P8.5 to adjust).
- 2026-12-16 · P7.5 · note · Not ticked (needs the RW user from P7.4). Agent pre-check with the root alias, bucket `k3s-ste-1-smoke-test-agent` (region `ste`, location `ste`): 50 MiB random object from the laptop over Tailscale, upload 9.1 MB/s (5.5 s), download 5.2 MB/s (9.6 s), sha256 identical (`cmp` identical, multipart ETag `-4`). From the node against `s3.ste.949x.net:9000` (LB .201, TLS, NFS-backed): 500 MB upload 47.5 MB/s, download 75.1 MB/s, `identical`. The laptop numbers are bound by the Tailscale/WAN path, not MinIO. Object and bucket deleted; `mc ls ste` empty; temp `mc`, scripts and files removed on the laptop and the node. Lifecycle rules not tested (P7.5 proper).
- 2026-12-16 · P7.6 · done · Both UIs owner-confirmed. `https://argocd.ste.949x.net/` and `https://s3-console.ste.949x.net/` return 200 with `CN=*.ste.949x.net` (Let's Encrypt). BackendTLSPolicy `s3-console` Accepted/ResolvedRefs True; HTTPRoute `s3-console` Accepted/ResolvedRefs True. D10 not needed. OV-6 answered (plan).
- 2026-12-16 · P7 · note · Resources: `kubectl top node` 517m CPU (6 %), 3392Mi (23 %) at rest (1090m right after the throughput test); top pods `s3-pool-0-0` 339m/324Mi, argocd-application-controller 272Mi, cilium 261Mi. `free`: 4.0G used, 11G available; `/` 9.5G of 98G. Package 54 °C, fans 2163/2004 RPM. `lan0-watchdog.timer` active, 0 `unhealthy` lines today, no link-down, USB-disconnect or NFS-server kernel messages in the last hour.
- 2026-12-16 · P8.2 · fix · Step 3 `mc` URL changed to the AIStor build (`dl.min.io/aistor/mc/release/linux-amd64/mc`) with a sha256 check; the community URL returns 410. P7.3/P7.5 also need the AIStor `mc` on the laptop.
- 2026-12-16 · P7 · note · Stopped before P7.4 (DECIDE D8, together) and P7.7 (physical, together). Current position set to the P6.5 sign-off, P7.4/P7.5 and P7.7.
- 2026-12-16 · D8 · decided · The `GLOBAL_RW` user at Steg gets the built-in `readwrite` policy, created manually by the owner. A declarative option exists (AIStor `AdminJob` CR `aistor.min.io/v1alpha1`, ops `admin/user/add` and `admin/policy/attach`; the ObjectStore CRD has no `users` field); the owner rejected it. OV-10 (Balzers' `GLOBAL_RW` policy) was not checked, `readwrite` was chosen directly.
- 2026-12-16 · P7.4 · done · Owner, with the AIStor `mc` and session-only `MC_HOST_ste` / `MC_HOST_sterw` env aliases built from `infisical secrets get` (no `~/.mc/config.json`): `mc admin user add ste ...`, `mc admin policy attach ste readwrite --user ...`; `mc admin user info` showed `readwrite` enabled.
- 2026-12-16 · P7.5 · partial · Owner as the RW user: `mc mb`, `pipe`, `cat`, `rb --force` on a test bucket, all OK. Not done: lifecycle rule import and the 1 GiB throughput test as the RW user. Agent earlier with the root user: 500 MB through the LB from the node, 47.5 MB/s up, 75.1 MB/s down.
- 2026-12-16 · D2 · correction · Second correction of the Tailscale routing text. The P7 check showed that the k3s-ste-1 Connector is the primary router for 10.97.0.0/16 (omni-local's primary routes are only 10.96.10/30/210/211.0/24, zendo has none, although both values files advertise 10.97.0.0/16; most likely the prefix was never approved for the Balzers Connectors). Traffic goes laptop to Tailscale to k3s-ste-1 directly, as originally planned. The Balzers routers would be failover only if the owner approves 10.97.0.0/16 for them (optional, undecided). One primary router per prefix. Plan sections D2, P0.7a, P1.6, P7.9 updated. Current position: P6.5 sign-off, then P7.7 (together), then P7.1 remaining, P7.9, P8.
- 2026-12-16 · P7.7 · skipped · Owner decision: the resilience tests (node reboot, NAS restart, dock power cut with MinIO on NFS) are not run. Accepted risk, recorded in the Phase 7 gate. Partial evidence only: the dock power cut and `lan0-watchdog` reboot passed on 2026-12-14 at Balzers before k3s (310 s, `lan0` recovered). MinIO on NFS after a NAS restart or forced reboot is untested. Position: P6.5 gate awaits owner sign-off; remaining P7.5 (lifecycle + RW throughput), P7.1, P7.9, P8.
- 2026-12-16 · P8.1 · done · `52unattended-upgrades-local` (Automatic-Reboot true, 04:30) written; `unattended-upgrades` and `apt-daily-upgrade.timer` enabled; allowed origins: Ubuntu defaults (`resolute`, `resolute-security`, ESM apps/infra security; no `-updates`); dry run: nothing pending. D7 decided as the default (owner go for P8).
- 2026-12-16 · P8.2 · partial · Step 3 done: `age` v1.4.0 in `/usr/local/bin`; AIStor `mc` RELEASE.2026-09-19T15-24-59Z from `dl.min.io/aistor/mc/release/linux-amd64/mc`, `sha256sum -c` OK, installed to `/usr/local/bin/mc`; node copies of the script and units identical to the repo (sha256); `/usr/local/sbin/k3s-state-backup` 0755, units 0644 in `/etc/systemd/system`, `daemon-reload` done, timer **not enabled** (disabled/inactive). `/etc/k3s-state-backup.env` root:root 0600 pre-filled with `S3_ALIAS_URL=https://s3.bal.949x.net:9000`, `S3_TARGET=k3s-ste-1-state-backup/k3s-ste-1`, `AGE_RECIPIENT` (PQ key from the plan, encrypt test OK); no key lines. Script run without keys stops before any work (`S3_ACCESS_KEY: parameter null or not set`, exit 1). Dry run of the archive step (no upload, temp dir removed): 8.6 MB `age-encryption.org/v1` file with `server/db/state.db`, `server/token`, `server/tls/`, `server/cred/`, `node/password`. `https://s3.bal.949x.net:9000/minio/health/live` 200 from the node, TLS verified. Resume: user step 1 (bucket, lifecycle, policy, user, Infisical) and step 4 (append keys), then agent step 5.
- 2026-12-16 · P8.5 · deviation · Licence-expiry reminder dropped: the AIStor Free licence has no expiry (OV-7). Step and plan risk row changed to "re-check `mc license info` when the licence is replaced".
- 2026-12-16 · P8.2 · done · Owner did steps 1 and 4 (bucket with 60-day ILM, policy, user, Infisical keys, key lines appended). Env file: `grep -c` = 2, `600 root:root`. Step 5: `daemon-reload`, timer enabled, first run `Result=success`, `uploaded k3s-ste-1-state-20261216T093630Z.tar.gz.age to k3s-ste-1-state-backup/k3s-ste-1` (8.4 MiB). Next run Thu 2026-12-17 03:17:12 CET. As the backup user (session-only alias in a root script, keys never printed): `mc ls`/`mc stat` show the object (8.4 MiB, `application/vnd.age`, expiration 2027-02-16 by rule `expiry`); `mc rm` = `Access Denied`, object kept; `mc ilm rule ls` = `Access Denied` (not in the policy), rule seen via `mc stat` instead. D6 = default.
- 2026-12-16 · P8.3 · partial · Prepared the owner's fish commands in P8.3: backup user keys (policy allows `GetObject`) in a session-only `MC_HOST_bal`, age key piped from Infisical into `age -d -i -` (checked locally with age v1.4.0 and a throwaway key: identity from stdin works, nothing on disk). Expect changed: macOS `file` says `data` for an age file, so the check is now `head -1` = `age-encryption.org/v1`. Current position set to P8.3 (owner).
- 2026-12-16 · P8.3 · done · Owner restored the latest backup on the Mac: downloaded the object with the backup user's keys, decrypted it with the offline PQ age key piped from Infisical project `k3s-ste-1-offline` via `age -d -i -` (never on disk), `PRAGMA integrity_check` returned `ok`, temp files cleaned up. Offline key path corrected everywhere to project `k3s-ste-1-offline`, env `prod`, folder `/`, key `K3S_STE_1_STATE_BACKUP_AGE_KEY`.
- 2026-12-16 · D9 · decided · None: no extra copy of the MinIO data (no bucket versioning, no Hyper Backup). Steg is itself the off-site copy; originals live at Balzers and on the clients. Revisit if a bucket ever holds data that exists only at Steg (versioning or Object Lock for that bucket; `readwrite` can delete versions). P8.4 ticked.
- 2026-12-16 · D7 · decided · Unattended upgrades (security only, automatic reboot 04:30) owner-accepted after the "go ahead".
- 2026-12-16 · P8.6 · note · Phase 8 gate checks met except the listed follow-ups (OV-3, OV-8/P7.1, P7.5, P7.7 skipped, P7.9, P2.10, P6.5 and P1.7 and P0.18 gates); awaiting owner sign-off. Plan status "operational, follow-ups open" (superseded on 2026-12-16 by the owner sign-off below). Next: PR for the doc branch.
- 2026-12-16 · OV-3 · answered · Both NAS disks are WD Red WD30EFRX (3 TB, CMR); SMART extended tests passed. Plan disk rows updated.
- 2026-12-16 · P1.7 · done · Owner checked: the DHCP range on network `Server` excludes .200-.220. Gate ticked.
- 2026-12-16 · P0.18 · done · Owner confirmed P0.1-P0.3 OK; P0.18 gate ticked.
- 2026-12-16 · P7.1/P7.5/P7.9/P2.10/P7.7 · closed · Closed by owner decision, not performed, not passed: P7.1 (UniFi ARP check, Balzers LAN test); P7.5 remainder (lifecycle import, RW throughput; RW `mb`/`pipe`/`cat`/`rb` done, root-user throughput 47.5 MB/s up and 75.1 MB/s down measured); P7.9 (Tailscale failover test); P2.10 (NAS notifications); P7.7 (recovery tests, accepted risk as recorded). Phase 7 gate updated.
- 2026-12-16 · P4.5/P5.5/P6.5/P8.6 · done · Owner signed off all four gates.
- 2026-12-16 · status · done · Bring-up complete, cluster operational, no open follow-ups. Plan status "operational (2026-12-16)". Current position: PR for the doc branch, then Day 2.
