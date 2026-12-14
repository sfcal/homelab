# Reverse Proxy (Caddy)

Caddy serves as the reverse proxy for all web-facing services. It runs as a Docker container with a custom-built image that includes the Cloudflare DNS plugin for automatic wildcard TLS certificates.

## File Locations

| File | Purpose |
|------|---------|
| `ansible/playbooks/infrastructure/networking/tasks/caddy.yml` | Installation and configuration task |
| `ansible/playbooks/infrastructure/networking/templates/Caddyfile.j2` | Reverse proxy configuration |
| `ansible/playbooks/infrastructure/networking/templates/compose.yaml.j2` | Docker Compose service definition |
| `ansible/playbooks/infrastructure/networking/templates/Dockerfile.j2` | Custom xcaddy build with Cloudflare plugin |
| `ansible/inventory/group_vars/site_<env>/proxy/*.yml` | Manual per-domain service definitions (non-catalog services) |
| `ansible/inventory/group_vars/all/vars.yml` | Registry entry generation and service aggregation |
| `ansible/inventory/group_vars/site_<env>/apps.yml` | App registry — `proxy:` blocks generate service entries |

## Architecture

The Caddyfile is generated from the unified `services` list. For each domain, a wildcard server block (`*.domain.tld`) is created with:

1. **TLS configuration** — Cloudflare DNS-01 ACME challenge for wildcard certificates
2. **Per-service matchers** — named host matchers (`@servicename`) route requests to the correct backend
3. **Reverse proxy directives** — each service gets a `handle` block with optional headers, encoding, and transport configuration

Only services with `proxied: true` and `enabled: true` (default) generate Caddy entries.

```
*.5am.video {
    tls { dns cloudflare ... }

    @plex host plex.5am.video
    handle @plex {
        reverse_proxy 10.2.20.5:32400
    }

    @sonarr host sonarr.5am.video
    handle @sonarr {
        reverse_proxy 10.2.20.5:8989
    }
}
```

## Applying Changes

A networking deploy that changes the Caddyfile reloads Caddy, it does not restart it (handler `Reload caddy`: `caddy reload` inside the container, fed the new file):

- No request is refused, and the ones in flight finish on the old config.
- Open websockets (Kasm desktops, Proxmox consoles, live views) are closed and reconnect.
- A Caddyfile that Caddy refuses fails the deploy at that handler, with Caddy's message naming the line. The old config keeps serving: fix the entry and deploy again.

The container itself restarts only when its image or `compose.yaml` changes (handler `Rebuild caddy`). The proxy is then away for a moment, or for up to 10 seconds if a long request (a stream, a download) is in flight: Caddy waits for it and Docker stops waiting after 10 seconds.

## TLS Certificate Management

Caddy obtains wildcard certificates for each domain using the Cloudflare DNS-01 ACME challenge. This means:

- No ports need to be publicly open for certificate validation
- One wildcard cert covers all subdomains per domain (e.g., `*.5am.video`)
- Certificates auto-renew before expiry

External traffic reaches Caddy via [port forwarding on the UDM Pro](unifi.md#port-forwarding) (ports 80 and 443).

The custom Docker image is built with `xcaddy` to include the `caddy-dns/cloudflare` plugin. Two environment variables authenticate with Cloudflare:

| Variable | Source | Purpose |
|----------|--------|---------|
| `CF_API_TOKEN` | SOPS-encrypted secrets | Cloudflare API token with DNS edit permissions |
| `CF_EMAIL` | SOPS-encrypted secrets | Cloudflare account email |

The Caddy container exposes ports `80`, `443`, and `2019` (admin API), and mounts persistent volumes for certificate storage.

## Service Definition Reference

Service entries come from two sources:

1. **App registry** — apps in the site's registry `group_vars/site_<env>/apps.yml` declare a `proxy:` block, and `registry_services` (in `group_vars/all/vars.yml`) generates their entries automatically. See [Registry-Generated Entries](#registry-generated-entries).
2. **Manual per-domain files** — YAML files under `ansible/inventory/group_vars/site_<env>/proxy/` (the site that is primary for the domain) for services outside the app registry: third-party devices (Proxmox, NAS, KVM, Haivision), the media stack, monitoring, Frigate, and cloud gaming. Each file defines a list variable (e.g., `wil_services`, `video_services`) that is aggregated into `services`.

The fields below apply to entries from both sources.

### Required Fields

---

#### `name`

Subdomain name. Combined with the domain to form the FQDN (e.g., `plex` becomes `plex.5am.video`).

**Type:** `string`

```yaml
name: plex
```

---

#### `backend_host`

IP address of the backend service.

**Type:** `string`

```yaml
backend_host: 10.2.20.5
```

---

#### `backend_port`

Port number of the backend service.

**Type:** `integer`

```yaml
backend_port: 32400
```

---

#### `proxied`

Controls both DNS resolution and Caddy proxy behavior:

- `true` — DNS resolves to `reverse_proxy_ip`, Caddy reverse proxies to the backend
- `false` — DNS resolves directly to `backend_host`, no Caddy entry generated

**Type:** `boolean`

```yaml
proxied: true
```

### Optional Fields

---

#### `enabled`

Set to `false` to disable both the DNS record and Caddy entry for this service. Useful for temporarily taking a service offline without removing its definition.

**Type:** `boolean`

**Default:** `true`

```yaml
enabled: false
```

---

#### `dns`

Controls DNS A record generation. Set to `"external"` to skip internal A record creation — useful for services that only need Cloudflare DNS records.

**Type:** `string`

**Default:** `"internal"`

```yaml
dns: external
```

---

#### `tls_skip_verify`

Skip TLS certificate verification when proxying to the backend. Use when the backend serves HTTPS with a self-signed certificate (e.g., Proxmox, Kasm).

**Type:** `boolean`

**Default:** `false`

```yaml
tls_skip_verify: true
```

---

#### `forward_headers`

Add `X-Real-IP`, `X-Forwarded-For`, and `X-Forwarded-Proto` headers to proxied requests. Enable when the backend needs the client's real IP address.

**Type:** `boolean`

**Default:** `false`

```yaml
forward_headers: true
```

---

#### `host_header`

Set to `"upstream"` to override the `Host` header with the upstream host and port. Required by services that validate the Host header (e.g., Plex).

**Type:** `string`

**Default:** not set

```yaml
host_header: upstream
```

---

#### `encode`

Enable response encoding. Reduces bandwidth for content-heavy services.

**Type:** `string`

**Default:** not set

```yaml
encode: gzip
```

---

#### `read_buffer`

Transport read buffer size in bytes. Increase for services with large response headers or streaming payloads.

**Type:** `integer`

**Default:** not set

```yaml
read_buffer: 8192
```

---

#### `no_service_worker`

Caddy answers the backend's `/serviceworker.js` itself, with a worker that replaces the backend's and handles no requests. Set on Kasm: its service worker passes every page navigation through itself, downloads included, and Firefox stops a service worker after 30 s idle even mid-download, so any download from a Kasm session that takes longer than 30 s fails. The backend loses only what its worker did (Kasm: an offline page). Browsers pick up the new worker the next time they open a page of the site.

**Type:** `boolean`

**Default:** `false`

```yaml
no_service_worker: true
```

---

#### `auth`

Require a login before proxying. Caddy checks for a session first and sends the browser to the site's [login page](sso.md) if there is none. Works for a service on any domain.

**Type:** `boolean`

**Default:** `false`

```yaml
auth: true
```

## Service Configuration Examples

### Minimal service

A basic proxied web application:

```yaml
- name: tools
  backend_host: 10.2.20.60
  backend_port: 8070
  proxied: true
```

### Media service with headers and encoding

Plex requires header forwarding, host header override, gzip encoding, and an increased read buffer:

```yaml
- name: plex
  backend_host: 10.2.20.5
  backend_port: 32400
  proxied: true
  encode: gzip
  forward_headers: true
  host_header: upstream
  read_buffer: 8192
```

### Self-signed backend

Proxmox serves HTTPS with a self-signed certificate:

```yaml
- name: vm
  backend_host: 10.2.20.7
  backend_port: 8006
  proxied: true
  tls_skip_verify: true
```

### DNS-only (non-proxied) service

A service that gets a DNS record pointing directly to its IP, with no Caddy proxy:

```yaml
- name: hmg
  backend_host: 10.2.20.186
  backend_port: 443
  proxied: false
```

## Registry-Generated Entries

Apps in a site's registry (`group_vars/site_<env>/apps.yml`) declare their DNS and proxy configuration inline via a `proxy:` block. A site's networking reads only its own registry, so the `domain` must be one of that site's zones:

```yaml
kasm:
  host_group: app_kasm
  # renovate: datasource=docker
  image: "lscr.io/linuxserver/kasm:1.18.1"
  port: 4443
  proxy:
    name: kasm             # Subdomain → kasm.wil.5am.cloud
    domain: wil.5am.cloud
    proxied: true          # Required — no default in the zone template
    tls_skip_verify: true
```

`registry_services` (in `group_vars/all/vars.yml`) is built from every `proxy:` block in the site's registry — on a top-level app or a one-level-nested sub-service (e.g., `apps.work.microbin.proxy`). For each block:

- **`backend_host` is derived** — the first inventory host of the app's `host_group`. If the group has no hosts in the inventory, the render fails loudly rather than silently dropping the entry.
- **`backend_port` defaults to the sibling `port`** — set `backend_port` inside the `proxy:` block to override it.
- **`name`, `domain`, and `proxied` are required** — `proxied` has no default in the zone template.
- **Optional fields pass through unchanged** — `tls_skip_verify`, `forward_headers`, `host_header`, `encode`, `read_buffer`, `no_service_worker`, `auth`, `dns`, and `enabled` behave exactly as in manual entries.

Apps without a `proxy:` block get no DNS record and no Caddy entry.

## Service Aggregation

`services` in `group_vars/all/vars.yml` aggregates the site's manual per-domain service lists (injecting the `domain` field) and appends the registry-generated entries, which already carry their `domain` from the `proxy:` block. Manual lists come first to keep zone and Caddyfile ordering stable. The result is then cut down to the zones of the host's site (its `zones` in `group_vars/all/sites.yml`):

```yaml
services: >-
  {{
    (
      (video_services | default([]) | map('combine', {'domain': '5am.video'}) | list) +
      (cloud_services | default([]) | map('combine', {'domain': '5am.cloud'}) | list) +
      (wil_services | default([]) | map('combine', {'domain': 'wil.5am.cloud'}) | list) +
      (ext_services | default([]) | map('combine', {'domain': 'ext.5am.cloud'}) | list) +
      (sfc_services | default([]) | map('combine', {'domain': 'sfc.al'}) | list) +
      (ldn_services | default([]) | map('combine', {'domain': 'ldn.5am.cloud'}) | list) +
      registry_services
    ) | selectattr('domain', 'in', sites[site].zones) | list
  }}
```

A list may aggregate even when no domain file defines it — the `default([])` keeps unused lists (e.g., `sfc_services` in WIL, whose services all live in the registry) as extension points.

Both BIND9 zone templates and the Caddyfile template consume the resulting `services` list.

## Best Practices

| Scenario | Configuration |
|----------|---------------|
| Modern web app with standard HTTP backend | `proxied: true` (no optional fields needed) |
| Backend with self-signed HTTPS (Proxmox, Kasm) | Add `tls_skip_verify: true` |
| Backend needs client IP (analytics, rate limiting) | Add `forward_headers: true` |
| Backend validates Host header (Plex) | Add `host_header: upstream` |
| Bandwidth-heavy streaming service | Add `encode: gzip` |
| Large response headers or websocket streams | Add `read_buffer: 8192` (or higher) |
| Service only accessible externally via Cloudflare | Add `dns: external` |
| Web UI that should sit behind the single sign-on login | Add `auth: true` |
| Temporarily take a service offline | Set `enabled: false` |

## Common Tasks

### Add a new service to an existing domain

**Registry apps** — add a `proxy:` block to the app's entry in its site's registry, `ansible/inventory/group_vars/site_<env>/apps.yml`:

```yaml
myapp:
  host_group: app_myapp
  # renovate: datasource=docker
  image: "myimage:latest"
  port: 8080
  proxy:
    name: myapp
    domain: wil.5am.cloud
    proxied: true
```

`backend_host` and `backend_port` are derived from the app's `host_group` and `port` — no manual entry is needed.

**Non-catalog services** (third-party devices, media stack, monitoring) — add an entry to the domain file, e.g., `ansible/inventory/group_vars/site_wil/proxy/wil.5am.cloud.yml`:

```yaml
- name: myapp
  backend_host: 10.2.20.60
  backend_port: 8080
  proxied: true
```

Then, for either path:

1. Deploy:

    ```bash
    task ansible:deploy-networking ENV=wil
    ```

2. Verify:

    ```bash
    # Check DNS
    dig myapp.wil.5am.cloud @10.2.20.53

    # Check HTTPS
    curl -I https://myapp.wil.5am.cloud
    ```

### Add a new domain

1. Add the domain to the site's `zones` in `ansible/inventory/group_vars/all/sites.yml`:

    ```yaml
    sites:
      wil:
        # ...
        zones: [5am.video, 5am.cloud, wil.5am.cloud, ext.5am.cloud, sfc.al, new.5am.cloud]
    ```

2. Create a service file in that site's folder, `ansible/inventory/group_vars/site_wil/proxy/new.5am.cloud.yml`:

    ```yaml
    ---
    new_services:
      - name: app
        backend_host: 10.2.20.60
        backend_port: 8080
        proxied: true
    ```

3. Add the new list to `services` in `ansible/inventory/group_vars/all/vars.yml`:

    ```yaml
    services: >-
      {{
        (
          ... +
          (new_services | default([]) | map('combine', {'domain': 'new.5am.cloud'}) | list) +
          registry_services
        ) | selectattr('domain', 'in', sites[site].zones) | list
      }}
    ```

4. Ensure the domain is registered with Cloudflare (required for TLS certificates)

5. Deploy networking at every site (the other sites become secondaries for the new zone):

    ```bash
    task ansible:deploy-networking ENV=wil
    task ansible:deploy-networking ENV=ldn
    ```

### Disable a service temporarily

Set `enabled: false` on the service entry (for registry apps, inside the `proxy:` block in `apps.yml`). This removes both the DNS record and the Caddy proxy entry without deleting the configuration:

```yaml
- name: myapp
  backend_host: 10.2.20.60
  backend_port: 8080
  proxied: true
  enabled: false
```

## Troubleshooting

**502 Bad Gateway** — Caddy can reach the backend but it's not responding. Check the backend container is running: `ssh <host> docker ps`. Verify `backend_port` matches the container's exposed port. A service with `auth: true` also answers 502 while oauth2-proxy is down: check `docker ps` on the networking VM.

**Certificate not issuing** — Check Caddy logs: `ssh <networking-ip> docker logs caddy`. Common causes: Cloudflare API token expired, domain not on Cloudflare, or Let's Encrypt rate limit hit.

**Service accessible via IP but not hostname** — The DNS record is missing or pointing to the wrong IP. Check with `dig <service>.<domain> @10.2.20.53` and verify the service entry in the domain file (or the app's `proxy:` block in `apps.yml` for registry apps).

**Headers not forwarded** — Ensure `forward_headers: true` is set on the service entry and redeploy networking.

**Deploy fails at `Reload caddy`** — Caddy refused the new Caddyfile and is still serving the old one. The error names the line of `/opt/caddy/Caddyfile` on the networking VM; fix the service entry it came from and redeploy networking.
