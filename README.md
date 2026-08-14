# DevOps 90-Minute Infra Challenge

Stack: Node/Express **backend** + **Redis** dependency, deployed to **kind**,
built/deployed via **GitHub Actions**, reliability feature =
**liveness/readiness probes** (+ resource requests/limits), failure scenario =
**database connectivity failure via a ConfigMap typo**.

## 0. Prereqs (install before you start the clock)
```bash
brew install kind kubectl kustomize docker   # or apt equivalents
kind version && kubectl version --client && docker version
```

## 1. Create the cluster
```bash
kind create cluster --name devops-challenge
kubectl cluster-info --context kind-devops-challenge
```

## 2. Build the image and load it into kind (fast local loop, no registry needed)
```bash
cd app
docker build -t backend:local .
cd ..
kind load docker-image backend:local --name devops-challenge
```

## 3. Point the manifest at the local image and deploy
```bash
cd k8s
kustomize edit set image IMAGE_PLACEHOLDER=backend:local
cd ..
kubectl apply -k k8s/
kubectl -n devops-challenge get pods -w
```

## 4. Verify it works
```bash
kubectl -n devops-challenge rollout status deployment/backend
kubectl -n devops-challenge port-forward svc/backend-svc 8080:80 &
curl http://localhost:8080/
curl http://localhost:8080/healthz
curl http://localhost:8080/readyz
```
Refresh a couple times — the `hits` counter increments and `pod` field
rotates between the two backend replicas, proving the Service is load
balancing across pods backed by a shared Redis.

## 5. CI/CD
Push this repo to GitHub. `.github/workflows/ci-cd.yaml` builds the image,
pushes it to GHCR, spins up a throwaway `kind` cluster inside the runner,
deploys with `kustomize`/`kubectl apply -k`, waits on rollout status, and
runs a curl smoke test against `/`, `/healthz`, `/readyz`. Trigger it with
a push to `main` and show the Actions log live in the demo.

## 6. Reliability feature: readiness/liveness probes
- **Why chosen:** it's the cheapest, highest-leverage reliability primitive
  in Kubernetes — most outages in small stacks come from traffic being
  routed to pods that aren't actually able to serve it yet (or anymore).
- **Problem it solves:** without readiness probes, a pod that's `Running`
  but can't reach Redis still receives traffic from the Service and users
  see 500s. Without liveness probes, a deadlocked-but-technically-alive
  process never gets restarted.
- **Design detail:** `/healthz` (liveness) never checks Redis;
  `/readyz` (readiness) does. This split matters — if liveness checked the
  dependency, a Redis blip would cause Kubernetes to kill and restart
  perfectly healthy backend pods, turning a dependency hiccup into a
  cascading restart storm.
- **Tradeoff:** more moving parts and two extra endpoints to maintain; a
  badly tuned `failureThreshold`/`periodSeconds` can cause flapping
  (removed from/re-added to the Service repeatedly) or mask a slow-starting
  dependency as a false failure. Also added resource `requests`/`limits`
  as a companion improvement — this makes scheduling predictable, but if
  set too tight it throttles/OOMKills the app under real load, so it needs
  real profiling in production rather than guessed numbers.

## 7. Failure simulation: database connectivity issue
Reproduce it:
```bash
kubectl -n devops-challenge apply -f k8s/01-configmap.BROKEN.yaml
kubectl -n devops-challenge rollout restart deployment/backend
```
Debugging sequence to narrate on camera:
```bash
kubectl -n devops-challenge get pods                    # Running, but not READY (e.g. 0/1)
kubectl -n devops-challenge get endpoints backend-svc    # empty -> Service has nowhere to route
kubectl -n devops-challenge describe pod <backend-pod>   # readiness probe failing, event log
kubectl -n devops-challenge logs <backend-pod>           # "[redis] connection error: ... redis-svc-typo"
kubectl -n devops-challenge exec -it <backend-pod> -- env | grep REDIS   # confirms wrong value injected
```
Narrate the reasoning: pods are `Running` (liveness is fine — the process
itself is healthy) but `0/1 Ready` (readiness is failing), and
`get endpoints` shows zero backends behind the Service — that's the
"why is curl hanging/failing" symptom. Logs point straight at a DNS/name
resolution failure to `redis-svc-typo`, which correlates with a config
change, not a code change — so root cause is a **ConfigMap value that no
longer matches the Redis Service name**, not an app bug.

Fix:
```bash
kubectl -n devops-challenge apply -f k8s/01-configmap.yaml
kubectl -n devops-challenge rollout restart deployment/backend
kubectl -n devops-challenge rollout status deployment/backend
curl http://localhost:8080/readyz    # back to 200
```

## 8. Tradeoffs / what I simplified (for the video's closing segment)
- **Single-node kind cluster, single Redis replica, no persistence
  (no PVC):** fine for a demo; in production Redis data disappears on pod
  restart and there's no HA — I'd add a PVC + Redis Sentinel/replica set
  or move to a managed Redis.
- **No ingress/TLS:** using NodePort + port-forward instead of a real
  ingress controller and certificates — would add an ingress-nginx +
  cert-manager stack for a real domain.
- **No autoscaling:** fixed 2 replicas. Under real load I'd add an HPA on
  CPU/memory or request latency.
- **CI deploys to a throwaway cluster, not a persistent staging/prod
  environment:** proves the pipeline mechanics but not real continuity
  between deploys; production would use a self-hosted runner or
  OIDC-federated access to a long-lived cluster, plus environment
  protection rules/approvals before prod.
- **Secrets aren't actually secret:** REDIS_HOST/PORT live in a plain
  ConfigMap, which is fine since they're not sensitive, but a real app
  with credentials would use Kubernetes Secrets (or Vault/External
  Secrets) instead — chose probes over secret management as *the* graded
  reliability feature since this stack has no real secrets to protect.
- **No automated tests beyond a curl smoke test:** no unit/integration
  test suite gating the pipeline — I'd add that before this touches
  anything real.

## 9. Suggested video timing (target ~10 min)
- 0:00–0:30 — one-line intro of the stack and what you'll show
- 0:30–4:00 — Live demo: `kubectl get pods/svc`, curl the app, trigger the
  GitHub Actions run and show it go green, show rollout status
- 4:00–6:30 — Architecture walkthrough: cluster, manifests, CI/CD flow,
  why probes were the chosen reliability feature
- 6:30–9:00 — Failure walkthrough: apply the broken ConfigMap live, run the
  debugging sequence above narrating each command's purpose, fix it, show
  recovery
- 9:00–10:30 — Tradeoffs: read through section 8 in your own words
