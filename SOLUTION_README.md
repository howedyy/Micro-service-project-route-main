# Microshop — Containerization, Docker Compose & Production Helm Chart Solution

This document details the complete DevOps solution built for **Microshop** (5 Node.js microservices + vanilla JS SPA frontend + PostgreSQL + Redis), covering the **Docker & Docker Compose** containerization layer, the **production-grade Kubernetes Helm chart** (`charts/microshop`), architecture diagrams, engineering decisions, and verified test evidence.

---

## 1. Deliverables Summary

| Area | Files Delivered | Key Highlights |
|---|---|---|
| **5 Production Dockerfiles** | `services/{gateway,user-service,product-service,order-service,notification-service}/Dockerfile` | `node:20-alpine`, `package*.json` layer caching, `npm ci --omit=dev`, non-root `USER node` (UID 1000), `NODE_ENV=production`, native Node `/health` `HEALTHCHECK` |
| **Docker Compose Stack** | `docker-compose.yml`, `docker-compose.override.yml` | 7 healthy containers, dual-network isolation (`edge` + `backend` with `internal: true`), `depends_on: condition: service_healthy`, named volumes (`postgres_data`, `redis_data` AOF), zero hardcoded secrets, host-test port override |
| **Config & Hygiene** | `.env.example`, `.gitignore`, `.dockerignore`, `scripts/*.sh` | Secret externalization, clean build contexts, normalized Unix LF endings and executable permissions |
| **Production Helm Chart** | `charts/microshop/` (`Chart.yaml`, `values.schema.json`, `values.yaml`, `values-dev.yaml`, `values-prod.yaml`, 15 templates) | Multi-env values, JSON Schema validation, Postgres & Redis `StatefulSet`s + PVCs, `readOnlyRootFilesystem: true`, `initContainers`, `checksum/*` rollouts, `HPA`, `PDB`, `Ingress`, 8 zero-trust `NetworkPolicy` manifests, and `helm.sh/hook: test` smoke-test pod |
| **Verification Evidence** | `docs/screenshots/01–13` | 7/7 healthy containers, **21/21 E2E tests**, **3/3 Playwright UI tests**, **3/3 strict `helm lint`**, **4/4 `helm test`**, non-root + read-only FS + 4 DBs verified |

---

## 2. Solution Architecture

### 2.1 Docker Compose Architecture (Dual-Network Isolation)

In production mode (`docker compose -f docker-compose.yml up -d`), **only `gateway` (`:8080`)** is published on the host and attached to the `edge` bridge network. All backend microservices, PostgreSQL, and Redis reside exclusively on the isolated `backend` bridge network (`internal: true`).

```mermaid
flowchart TD
    Client["Browser / API Client"] -->|HTTP :8080| GW["gateway :8080\n(edge + backend)\nJWT · Rate Limit · SPA"]

    subgraph BackendNet["Isolated Docker Network: backend (internal: true)"]
        GW -->|"x-internal-token + x-user-*"| US["user-service :3001"]
        GW -->|"x-internal-token + x-user-*"| PS["product-service :3002"]
        GW -->|"x-internal-token + x-user-*"| OS["order-service :3003"]
        GW -->|"x-internal-token + x-user-*"| NS["notification-service :3004"]

        OS -->|"/internal/reserve & /release"| PS

        US --> PG[("PostgreSQL 16\nusers_db · products_db\norders_db · notifications_db\n[postgres_data volume]")]
        PS --> PG
        OS --> PG
        NS --> PG

        GW --> RD[("Redis 7 (AOF)\nCache · Revocation · Rate Limit\nStream: events\n[redis_data volume]")]
        US --> RD
        PS --> RD
        OS --> RD
        NS <-->|"Consumer Group"| RD
    end
```

### 2.2 Kubernetes & Helm Production Architecture (`charts/microshop`)

The Helm chart deploys all 7 workloads into an isolated namespace (`microshop`) with zero-trust `NetworkPolicy` enforcement, hardened non-root read-only pods, stateful storage via `StatefulSet` + `PersistentVolumeClaim`, and production HA controls (`HPA`, `PDB`, `Ingress`, `podAntiAffinity`).

```mermaid
flowchart TD
    User["External Traffic"] --> ING["Ingress (TLS / nginx)\nor NodePort (dev)"]
    ING --> GW_SVC["Service: microshop-gateway :8080"]

    subgraph NS["Kubernetes Namespace: microshop (Default-Deny Ingress NetworkPolicy)"]
        GW_SVC --> GW_DEP["Deployment: gateway\nHPA + PDB · Non-root · ReadOnlyFS"]

        GW_DEP --> US_SVC["ClusterIP: user-service :3001"]
        GW_DEP --> PS_SVC["ClusterIP: product-service :3002"]
        GW_DEP --> OS_SVC["ClusterIP: order-service :3003"]
        GW_DEP --> NS_SVC["ClusterIP: notification-service :3004"]

        US_SVC --> US_DEP["Deployment: user-service\ninitContainer + Probes + HPA + PDB"]
        PS_SVC --> PS_DEP["Deployment: product-service\ninitContainer + Probes + HPA + PDB"]
        OS_SVC --> OS_DEP["Deployment: order-service\ninitContainer + Probes + HPA + PDB"]
        NS_SVC --> NS_DEP["Deployment: notification-service\ninitContainer + Probes + HPA + PDB"]

        OS_DEP -->|NetworkPolicy Allowed| PS_SVC

        US_DEP & PS_DEP & OS_DEP & NS_DEP --> PG_SVC["ClusterIP: postgres :5432"]
        PG_SVC --> PG_STS[("StatefulSet: postgres-0\nPVC + init.sql ConfigMap")]

        GW_DEP & US_DEP & PS_DEP & OS_DEP & NS_DEP --> RD_SVC["ClusterIP: redis :6379"]
        RD_SVC --> RD_STS[("StatefulSet: redis-0\nPVC + AOF Persistence")]

        CM["ConfigMap: microshop-config"] -.-> GW_DEP & US_DEP & PS_DEP & OS_DEP & NS_DEP
        SEC["Secret: microshop-secrets\n(or existingSecret)"] -.-> GW_DEP & US_DEP & PS_DEP & OS_DEP & NS_DEP & PG_STS
        SA["ServiceAccount: microshop\nautomount: false"] -.-> GW_DEP & US_DEP & PS_DEP & OS_DEP & NS_DEP
    end
```

---

## 3. How We Implemented the Solution

### Phase 1 — Repository Hygiene & 5 Production Dockerfiles
1. **Hygiene & Secrets:**
   - Created `.gitignore` to exclude `.env`, `node_modules/`, `.local-run/`, and logs.
   - Created `.dockerignore` to exclude `.git`, `.env*`, `tests/`, `scripts/`, `infra/`, `shared/`, `docs/`, and markdown files from build contexts.
   - Created `.env.example` (matching test defaults `POSTGRES_USER=app`, `POSTGRES_PASSWORD=app_password`, `ADMIN_EMAIL=admin@shop.local`, `ADMIN_PASSWORD=admin123`, plus `JWT_SECRET` and `INTERNAL_TOKEN`) and copied it to local `.env`.
   - Normalized shell scripts with `sed -i 's/\r$//' scripts/*.sh && chmod +x scripts/*.sh`.
2. **Container Images (`node:20-alpine`):**
   - Wrote dedicated `Dockerfile`s inside all 5 `services/<name>/` directories.
   - Copied `package*.json` before application source and ran `npm ci --omit=dev && npm cache clean --force` for optimal Docker layer caching and compact ~201MB images.
   - Enforced least privilege via `COPY --chown=node:node` and `USER node` (UID 1000).
   - Configured `ENV NODE_ENV=production`, `EXPOSE`, and a native Node.js 20 `fetch`-based `HEALTHCHECK` against `http://127.0.0.1:<PORT>/health` (no `curl` package required).
   - Built `gateway` using the repo root (`context: .`, `dockerfile: services/gateway/Dockerfile`) so `frontend/` is copied into `/app/frontend` with `ENV FRONTEND_DIR=/app/frontend`.

### Phase 2 — Docker Compose Orchestration & Host Testing Override
1. **`docker-compose.yml`:**
   - Orchestrates all 7 containers (`postgres:16-alpine`, `redis:7-alpine`, and all 5 Node.js services) with `restart: unless-stopped`.
   - Zero hardcoded secrets: enforces required `.env` variables with `${VAR:?...}` syntax.
   - Mounts `./infra/postgres/init.sql:/docker-entrypoint-initdb.d/init.sql:ro` to initialize `users_db`, `products_db`, `orders_db`, and `notifications_db`.
   - Uses named volumes `postgres_data` and `redis_data` (with `--appendonly yes`).
   - Defines healthchecks on all 7 containers (`pg_isready -h 127.0.0.1`, `redis-cli ping`, and Node `/health` checks) and strict `depends_on` ordering with `condition: service_healthy`.
   - Isolates all backend workloads on `backend` (`internal: true`) and exposes only `gateway` on `8080:8080`.
2. **`docker-compose.override.yml`:**
   - Exposes `127.0.0.1:5432:5432` (Postgres), `127.0.0.1:6379:6379` (Redis), and `127.0.0.1:3002:3002` (`product-service`, required by Test #3 gateway-bypass check) when running `./scripts/test.sh` from the host.

### Phase 3 — Production-Grade Helm Chart (`charts/microshop/`)
1. **Chart & Schema:** Created `Chart.yaml`, `.helmignore`, and `values.schema.json` to validate values automatically during `helm lint`, `install`, and `upgrade`.
2. **Multi-Environment Values:**
   - `values.yaml`: production-grade defaults.
   - `values-dev.yaml`: Minikube overrides (1 replica, `IfNotPresent`, auto-allocated `NodePort`, compact storage/memory).
   - `values-prod.yaml`: production HA overrides (2+ replicas, `Always` pullPolicy, HPA + PDB enabled, TLS-ready `Ingress`, `existingSecret` support).
3. **Kubernetes Best Practices Built Into Templates:**
   - **Security Hardening:** Dedicated `ServiceAccount` (`automountServiceAccountToken: false`), `enableServiceLinks: false`, Pod/Container `securityContext` (`runAsNonRoot: true`, UID `1000`, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault`), and ephemeral `/tmp` `emptyDir`.
   - **Zero-Trust Networking:** 8 `NetworkPolicy` resources (`default-deny-ingress` + least-privilege ingress rules: only `gateway` accepts external traffic; backend services accept traffic only from `gateway`, plus `order-service -> product-service`; Postgres only from the 4 backend services; Redis only from the 5 app services).
   - **Stateful Storage:** `StatefulSet`s with `volumeClaimTemplates` PVCs for Postgres (`PGDATA=/var/lib/postgresql/data/pgdata` to avoid `lost+found` collisions) and Redis (AOF enabled).
   - **Reliability & Rollouts:** `initContainers` waiting for DB/Redis/upstream TCP readiness, `startupProbe`/`readinessProbe`/`livenessProbe`, `RollingUpdate` (`maxUnavailable: 0`), `checksum/config` & `checksum/secret` annotations for automatic restarts on config changes, `podAntiAffinity`, `HorizontalPodAutoscaler` (`autoscaling/v2`), and `PodDisruptionBudget` (`policy/v1`).
   - **Verification Hook:** `templates/tests/test-connection.yaml` (`helm.sh/hook: test`) running 4 in-cluster smoke checks via `helm test`.

### Phase 4 — Key Real-World Gotchas Caught & Resolved
- **Admin Seeding:** `user-service` only seeds `admin@shop.local` when `ADMIN_EMAIL` and `ADMIN_PASSWORD` are supplied — wired into `.env`, `docker-compose.yml`, and Helm `secret.yaml`.
- **Postgres Healthcheck Race:** Using `pg_isready -h 127.0.0.1` over TCP (rather than Unix socket) ensures Postgres reports healthy only *after* `init.sql` finishes creating all 4 databases.
- **Minikube NodePort Collision:** Changed `values-dev.yaml` `nodePort` to `null` (auto-allocated by Kubernetes) so the chart installs cleanly even when port `30080` is already in use.
- **Helm Test Logs:** Set `helm.sh/hook-delete-policy: before-hook-creation` so `helm test --logs` can always retrieve and print test output.
- **Browser Secure Context (`crypto.randomUUID()`):** Accessing the UI via `http://localhost:8080` (using SSH local forwarding `-L 8080:localhost:8080` or `kubectl port-forward`) ensures browser `crypto.randomUUID()` works during checkout.

---

## 4. Quick Start Commands

### Docker Compose
```bash
# 1. Configure environment
cp .env.example .env

# 2. Production mode (only port 8080 exposed, backend isolated)
docker compose -f docker-compose.yml up --build -d --wait
docker compose -f docker-compose.yml ps

# 3. Testing mode (enables docker-compose.override.yml + runs 21 E2E & 3 UI tests)
docker compose up -d --wait
./scripts/test.sh
```

### Kubernetes & Helm (Minikube / Production)
```bash
# 1. Lint & inspect production manifests
helm lint --strict ./charts/microshop -f ./charts/microshop/values-prod.yaml
helm template microshop ./charts/microshop -f ./charts/microshop/values-prod.yaml

# 2. Deploy to Minikube (after loading microshop/*:1.0.0 images)
helm upgrade --install microshop ./charts/microshop \
  -n microshop --create-namespace \
  -f ./charts/microshop/values-dev.yaml \
  --wait --timeout 5m

# 3. Verify pods, PVCs, NetworkPolicies & Helm smoke tests
kubectl get all,pvc,cm,secret,netpol -n microshop
helm test microshop -n microshop --logs

# 4. Access UI locally
kubectl port-forward -n microshop svc/microshop-gateway 8080:8080
```

---

## 5. Verified Test Results & Screenshots

### Summary Matrix

| Test Category | Result | Details |
|---|---|---|
| **Docker Compose Prod Stack** | **PASS (7/7 Healthy)** | Only `gateway:8080` exposed; all 7 containers `(healthy)` |
| **Container Non-Root & Images** | **PASS (5/5 Services)** | All 5 run as `uid=1000(node)`; Alpine images ~201MB |
| **API Health, Cache & Auth** | **PASS** | `/api/health` `200 OK` (5/5 up), `x-cache`/`x-ratelimit-*` headers, `/api/orders` `401` |
| **E2E API & Integration Suite** | **PASS (21/21, 0 fail)** | `e2e.test.js` completed in `5.58s` (DB, Redis, saga, concurrency, Streams, JWT) |
| **Playwright Browser UI Suite** | **PASS (3/3, 0 fail)** | `ui.test.js` completed in `8.66s` (customer flow, admin flow, error handling) |
| **Helm Strict Lint & Render** | **PASS (3/3 Profiles)** | `0 chart(s) failed` across default, dev, and prod (`38` K8s resources rendered) |
| **Kubernetes Stateful & NetPol** | **PASS** | Postgres (`1Gi`) & Redis (`512Mi`) PVCs `Bound`; 8 zero-trust `NetworkPolicy` objects |
| **Helm Test Hook (`helm test`)** | **PASS (4/4 Checks)** | `Phase: Succeeded` (`/api/health`, SPA HTML, `/api/products`, `401` on `/api/orders`) |
| **K8s Security & DB Isolation** | **PASS** | `uid=1000(node)`, `Read-only file system` on `/app`, all 4 Postgres DBs present |

---

### Part A — Docker & Docker Compose Verification

#### 1. Locked-Down Production Stack (7/7 Healthy, Only Port `8080` Exposed)
![Docker Compose Production Healthy Stack](docs/screenshots/01-compose-healthy-stack.png)

#### 2. Non-Root Execution (`uid=1000(node)`) & Compact Alpine Images
![Non-root UID 1000 and Image Sizes](docs/screenshots/02-compose-nonroot-and-images.png)

#### 3. Aggregated Health (`200 OK`, All 5 Services Up) & Public Product Catalogue
![API Health and Products Endpoint](docs/screenshots/03-api-health-and-products.jpg)

#### 4. Authentication Enforcement (`401 Unauthorized` on Protected Route)
![API Auth 401 Enforcement](docs/screenshots/04-api-auth-401.png)

#### 5. Automated E2E API & Integration Suite — 21/21 Passed (`fail 0`)
![21 E2E Integration Tests Passed](docs/screenshots/05-e2e-tests-21-passed.jpg)

#### 6. Automated Playwright Browser UI Suite — 3/3 Passed (`fail 0`)
![3 Playwright UI Tests Passed](docs/screenshots/06-ui-tests-3-passed.jpg)

#### 7. Live Microshop Web UI (`http://localhost:8080` — 5 Green Status Dots & Redis Cache)
![Live Microshop Web UI](docs/screenshots/07-live-web-ui.jpg)

---

### Part B — Kubernetes & Helm Chart Verification

#### 8. Strict `helm lint` Across All Profiles & 38 Production K8s Resources Rendered
![Helm Lint and Production Render](docs/screenshots/08-helm-lint-and-prod-render.png)

#### 9. Kubernetes Services, Deployments, StatefulSets & Bound PVCs (`microshop` Namespace)
![Kubernetes Services StatefulSets and PVCs](docs/screenshots/09-k8s-services-statefulsets-pvcs.jpg)

#### 10. ConfigMaps, Secrets & All 8 Zero-Trust NetworkPolicies
![Kubernetes ConfigMaps Secrets and NetworkPolicies](docs/screenshots/10-k8s-configmaps-secrets-netpol.jpg)

#### 11. Built-In Helm Test Hook (`helm test microshop -n microshop --logs` — `Phase: Succeeded`)
![Helm Test Smoke Suite Passed](docs/screenshots/11-helm-test-passed.jpg)

#### 12. Kubernetes Pod Hardening (`uid=1000(node)`, Read-Only Root FS) & 4 Isolated Databases
![Kubernetes Pod Security and Postgres Databases](docs/screenshots/12-k8s-security-and-databases.png)

#### 13. Live Traffic Served Through Kubernetes Gateway via `kubectl port-forward`
![Kubernetes Port Forward Serving Live Traffic](docs/screenshots/13-k8s-port-forward-live.png)
