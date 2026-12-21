# Architecture

How the four pipeline stages connect to produce a running homelab.

## Pipeline

```mermaid
graph LR
    A[Packer] -->|VM templates| B[Terraform]
    B -->|Provisioned VMs| C[Ansible]
    C -->|Configured hosts| D[Docker]
```

| Stage | Tool | What It Does |
|-------|------|-------------|
| 1. Templates | Packer | Builds cloud-init-enabled Ubuntu images (and a Windows one) on Proxmox |
| 2. Provisioning | Terraform | Clones templates into VMs with static IPs, CPU, memory, disk |
| 3. Configuration | Ansible | Installs packages, deploys Docker Compose services, configures networking |
| 4. Runtime | Docker Compose | Runs all application containers |

## Deployment Order

Infrastructure services have dependencies and must deploy in order:

```mermaid
graph TD
    N[Networking] --> CA[Certificate Authority]
    N --> NTP[Time Server]
    CA --> M[Monitoring]
    NTP --> M
    M --> Apps[Applications]
```

```bash
task ansible:deploy-networking ENV=wil   # 1. DNS, Caddy, Tailscale
task ansible:deploy-ca ENV=wil           # 2. Step-CA
task ansible:deploy-ntp ENV=wil          # 3. Chrony
task ansible:deploy-monitoring ENV=wil   # 4. Prometheus
task ansible:deploy-media ENV=wil        # 5. Applications
```

!!! warning
    The **networking** VM must exist before all others — it runs BIND9, which is the nameserver for every other VM.

## Repository Structure

```
ansible/                    Playbooks, roles, one inventory for both sites
terraform/                  VM provisioning with per-environment tfvars
packer/                     VM template definitions (Ubuntu, Windows)
.taskfiles/                 Modular Taskfile configs per tool
docs/                       This documentation site
Taskfile.yaml               Root task runner entry point
```

## Services

### Infrastructure

| Service | Host Group | IP (WIL) | Purpose |
|---------|-----------|----------|---------|
| BIND9, Caddy, oauth2-proxy, Tailscale, DDNS | `infra_networking` | 10.2.20.53 | DNS, reverse proxy, VPN |
| Step-CA | `infra_ca` | 10.2.20.9 | Private certificate authority |
| Chrony | `infra_ntp` | none at the moment (was 10.2.20.123) | NTP time synchronization |
| Prometheus | `infra_monitoring` | 10.2.20.30 | Metrics |
| Grafana, Homepage | `infra_dashboard` | 135.148.219.216 (OVH VPS, tailnet only) | Metrics dashboards and service dashboard for both sites |

### Applications

| Service | Host Group | Purpose |
|---------|-----------|---------|
| Media stack (Plex, *arr) | `app_mediastack` | Media management and streaming |
| Calibre-Web Automated | `app_calibre` | E-book library in the browser (the Mac mini in wil) |
| Grist | `app_work` | Spreadsheets kept as a small database |
| Ignis | `app_ignis` | Obsidian in the browser (the Mac mini in wil) |
| iSponsorBlockTV | `app_isponsorblocktv` | Skips sponsor segments on YouTube TV apps |
| Kasm | `app_kasm` | Browser-based desktops |
| KOReader Sync | `app_kosync` | KOReader reading-progress sync server |
| Squid | `app_squid` | Forward proxy: the browser Hermes drives in wil goes out through ldn |
| marimo | `app_marimo` | Notebooks of the ml-research repo, with an NVIDIA GPU (wil's ML host) |
| MicroBin | `app_work` | Pastebin |
| Miniflux | `app_miniflux` | RSS reader |
| Restreamer | `app_work` | Video streaming relay |
| Steam Headless | `app_gaming` | Game streaming to a browser or Moonlight (Intel Arc Pro B50 SR-IOV VF) |
| RomM | `app_gaming` | ROM manager |
| Hermes Agent | `app_hermes` | AI agent on the Claude subscription |

## Key Design Decisions

- **Docker Compose over Kubernetes** — simpler to operate, sufficient for homelab scale
- **Split-horizon DNS with BIND9** — internal clients resolve to internal IPs, external clients to public IP
- **SOPS + Age** — secrets encrypted at rest, committed to Git, decrypted at deploy time
- **Caddy** — automatic HTTPS with wildcard certificates via Cloudflare DNS-01
- **Task runner** — single CLI entry point for all Packer, Terraform, and Ansible operations
- **Data-driven app deployment** — most apps share a common `deploy-app.yml` playbook pattern, configured via `apps.yml`
