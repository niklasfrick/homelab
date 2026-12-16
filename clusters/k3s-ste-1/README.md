# k3s-ste-1 (Steg) bootstrap

Single-node k3s on an old MacBook Pro 15" 2017 (MacBookPro14,3: i7-7820HQ 4c/8t, 16 GB, 500 GB NVMe, USB-C Ethernet dock; Ubuntu Server 26.04 LTS amd64) at the second site, Steg. It runs a MinIO AIStor S3 target (`https://s3.ste.949x.net:9000`, region `ste`) with its data on a Synology DS213+ over NFS.

- Plan (what and why): [`docs/sites/k3s-ste-1.md`](../../docs/sites/k3s-ste-1.md)
- Runbook (step by step, progress tracking): [`docs/sites/k3s-ste-1-runbook.md`](../../docs/sites/k3s-ste-1-runbook.md)

This README is the short bootstrap order. The runbook has the checks, expected output and what-ifs for every step.

## Files

| Path | Purpose |
| --- | --- |
| `scripts/bootstrap-host.sh` | Idempotent host setup after the Ubuntu install: NTP wait, upgrade with apt timers paused, packages, sysctl/journald/networkd drop-ins, key-only SSH, lid ignored, sleep masked, mbpfan, upower power-off on critical battery, swap and Wi-Fi off, `lan0-watchdog` timer (reboots after 300 s without `lan0`, capped at 3/h and 6/24 h), ModemManager purged and masked, pinned age release binary in `/usr/local/bin` instead of apt `age` (PQ backup recipient needs >= 1.3) (runbook P0.14) |
| `netplan/50-k3s-ste-1.yaml` | Static 10.97.10.101 on the USB NIC, matched by kernel driver (`r8152`, `r8153_ecm`, `ax88179_178a`, not by name) and renamed to `lan0` (runbook P0.17) |
| `netplan/50-k3s-ste-1-dhcp.yaml` | Same match and name, DHCP: Balzers dry run (runbook P0.13) |
| `k3s/config.yaml` | k3s server config, installed as `/etc/rancher/k3s/config.yaml` |
| `k3s/k3s-version.yaml` | Pinned k3s release (Renovate) |
| `scripts/install-k3s.sh` | Prerequisite checks + pinned k3s install, run on the node |
| `scripts/k3s-state-backup.sh`, `systemd/k3s-state-backup.*` | Daily age-encrypted backup of the k3s server state to S3 (runbook P8) |

The server subnet 10.97.10.0/24 and the host IPs in it are decided (D1, 2026-12-13): gateway 10.97.10.1, NAS 10.97.10.3, node 10.97.10.101, LB pool 10.97.10.200-220 (Gateway .200, S3 .201). If one changes, edit the plan's network table first, then every file that repeats the IP (`grep -rn "10.97.10" apps clusters`).

## Prerequisites

Laptop: `kubectl`, `helm`, `infisical`, `mc`, SSH key. Infisical holds (runbook P0):

| Infisical path | Keys |
| --- | --- |
| `/infisical` | `K3S_STE_1_INFISICAL_CLIENT_ID`, `K3S_STE_1_INFISICAL_CLIENT_SECRET` (machine identity of this cluster) |
| `/argocd` | `K3S_STE_1_GITHUB_OIDC_CLIENT_ID`, `K3S_STE_1_GITHUB_OIDC_CLIENT_SECRET` |
| `/minio-aistor-s3-ste` | `K3S_STE_1_ROOT_USER`, `K3S_STE_1_ROOT_PASSWORD`, `K3S_STE_1_AISTOR_LICENSE`, `GLOBAL_RW_ACCESS_KEY`, `GLOBAL_RW_SECRET_KEY` |
| `/tailscale` | `K3S_STE_1_TS_OPERATOR_CLIENT_ID`, `K3S_STE_1_TS_OPERATOR_CLIENT_SECRET` (Tailscale OAuth client of the operator, runbook P0.7a) |

## Bootstrap order

Run from the repo root on the laptop unless noted. Chart versions come from the Argo CD values, so the bootstrap installs exactly what Argo CD adopts later:

```bash
ver() { awk -v app="$1" '$1==app":"{f=1;next} f&&/targetRevision:/{print $2; exit}' \
  apps/argocd-apps/settings/k3s-ste-1/k3s-ste-1-argocd-apps-helm-values.yaml; }
ver cilium   # -> 1.20.5
```

### 0. OS

Install Ubuntu Server 26.04 LTS amd64 from a USB stick with the standard installer (hold Option at power-on, pick "EFI Boot"): entire disk with LVM (`ubuntu-lv` 100G, rest of `ubuntu-vg` free for TopoLVM later, no encryption), user `niklas`, host name `k3s-ste-1`, OpenSSH server with the admin key, no snaps. Details: runbook P0.9-P0.11. Then, from the laptop:

```bash
scp -r clusters/k3s-ste-1 niklas@<node>:~/
# NIC name lan0: install the netplan file (DHCP for the dry run, static at Steg), reboot (runbook P0.13, P0.17)
# Never run bootstrap-host.sh directly over SSH: the upgrade can drop the
# network and kill it halfway. Run it in a transient unit, poll, then reboot
# (runbook P0.14):
ssh niklas@<node> 'sudo systemd-run --unit=bootstrap-host --property=Type=oneshot \
  --property=RemainAfterExit=yes --no-block /home/niklas/k3s-ste-1/scripts/bootstrap-host.sh'
ssh niklas@<node> 'systemctl show -p ActiveState,Result bootstrap-host; journalctl -u bootstrap-host -n 20 -o cat'
ssh niklas@<node> 'sudo reboot'   # once Result=success and the journal ends with "bootstrap done"
```

### 1. k3s (on the node)

```bash
scp -r clusters/k3s-ste-1 niklas@k3s-ste-1.ste.949x.net:~/
ssh niklas@k3s-ste-1.ste.949x.net 'sudo ~/k3s-ste-1/scripts/install-k3s.sh'
```

Fetch the kubeconfig and point it at the DNS name:

```bash
ssh niklas@k3s-ste-1.ste.949x.net 'sudo cat /etc/rancher/k3s/k3s.yaml' \
  | sed -e 's#https://127.0.0.1:6443#https://k3s-ste-1.ste.949x.net:6443#' -e 's/: default$/: k3s-ste-1/' \
  > ~/.kube/k3s-ste-1.yaml
export KUBECONFIG=~/.kube/k3s-ste-1.yaml
kubectl get nodes   # k3s-ste-1 NotReady (no CNI yet)
```

### 2. Gateway API CRDs, Cilium, Cilium config

```bash
# Rendered and applied server-side, not `helm install`: the release secret
# would exceed the 1 MiB Secret limit (seen in the P0.15 dry run). Argo CD
# adopts the CRDs later. Install them before Cilium, or the chart skips the
# GatewayClass (it checks the API at render time).
helm template gateway-api-crds apps/gateway-api-crds/helm --namespace kube-system \
  -f apps/gateway-api-crds/settings/k3s-ste-1/k3s-ste-1-gateway-api-crds-helm-values.yaml \
  | kubectl apply --server-side --field-manager=argocd-controller -f -

helm repo add cilium https://helm.cilium.io/ && helm repo update cilium
helm upgrade --install cilium cilium/cilium --version "$(ver cilium)" \
  --namespace kube-system \
  -f apps/cilium/settings/global-cilium-helm-values.yaml \
  -f apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-helm-values.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=10m
kubectl -n kube-system rollout status ds/cilium-envoy --timeout=10m   # envoy check, runbook P4

helm upgrade --install cilium-config apps/cilium/helm/cilium-config \
  --namespace kube-system \
  -f apps/cilium/settings/k3s-ste-1/k3s-ste-1-cilium-config-helm-values.yaml
kubectl get nodes   # Ready
```

There is no BGP and no node label to set: LB IPs are announced by ARP (CiliumL2AnnouncementPolicy).

### 3. External Secrets Operator

Install without values first (the ClusterSecretStore in the values needs the CRDs):

```bash
helm repo add external-secrets https://charts.external-secrets.io && helm repo update external-secrets
helm upgrade --install external-secrets external-secrets/external-secrets \
  --version "$(ver external-secrets)" --namespace external-secrets --create-namespace --wait
```

Create the Infisical credentials of the k3s-ste-1 machine identity (the user runs this, so the values stay out of any transcript):

```bash
kubectl create secret generic infisical-auth-credentials \
  --namespace=external-secrets \
  --from-literal=clientId="$(infisical secrets get --token="$INFISICAL_TOKEN" --projectId="$INFISICAL_PROJECT_ID" --env=prod --path=/infisical K3S_STE_1_INFISICAL_CLIENT_ID --plain)" \
  --from-literal=clientSecret="$(infisical secrets get --token="$INFISICAL_TOKEN" --projectId="$INFISICAL_PROJECT_ID" --env=prod --path=/infisical K3S_STE_1_INFISICAL_CLIENT_SECRET --plain)"
```

Then install with the values (adds the `infisical-secret-store` ClusterSecretStore):

```bash
helm upgrade --install external-secrets external-secrets/external-secrets \
  --version "$(ver external-secrets)" --namespace external-secrets \
  -f apps/external-secrets/settings/global-external-secrets-helm-values.yaml --wait
kubectl get clustersecretstore infisical-secret-store   # READY True
```

### 4. Argo CD

```bash
helm repo add argo https://argoproj.github.io/argo-helm && helm repo update argo
helm upgrade --install argocd argo/argo-cd --version "$(ver argocd)" \
  --namespace argocd --create-namespace

helm upgrade --install argocd-init apps/argocd/helm/argocd-init \
  --namespace argocd \
  -f apps/argocd/settings/k3s-ste-1/k3s-ste-1-argocd-init-helm-values.yaml
```

Argo CD now syncs `argocd-apps` with `apps/argocd-apps/settings/k3s-ste-1/k3s-ste-1-argocd-apps-helm-values.yaml` and adopts everything above: gateway-api-crds, cilium (+config), external-secrets, argocd itself, then cert-manager, csi-driver-nfs, aistor-operator, aistor-objectstore and tailscale-operator.

Argo CD follows the default branch: the k3s-ste-1 values must be on `main` before this step.

### 5. Check

```bash
kubectl get applications -n argocd             # all Synced / Healthy
kubectl -n kube-system get svc cilium-gateway-internal-gateway   # EXTERNAL-IP 10.97.10.200
kubectl -n aistor-objectstore get svc s3-ste                      # EXTERNAL-IP 10.97.10.201
curl -sI https://s3.ste.949x.net:9000/minio/health/live          # HTTP 200, valid cert
```

UIs: `https://argocd.ste.949x.net`, `https://s3-console.ste.949x.net`.

## Reset k3s (keeps the OS)

Cilium leaves interfaces and iptables rules behind. Remove them before the k3s uninstall script, or the node can lose its network until reboot:

```bash
sudo ip link delete cilium_host; sudo ip link delete cilium_net; sudo ip link delete cilium_vxlan
sudo sh -c 'iptables-save | grep -iv cilium | iptables-restore; ip6tables-save | grep -iv cilium | ip6tables-restore'
sudo /usr/local/bin/k3s-uninstall.sh
```
