# Verification record

Date: 2026-12-20
Commit: 58362a7af75fcea517ffcbc646a2c794bfbb3dbb

## Assignment evidence mapping

| Assignment task | Evidence |
| --- | --- |
| 1a-1b REST/JWT/role behavior | `02-integration-smoke.log` |
| 1c Swagger/OpenAPI UI and examples | `11-openapi-swagger-check.log`, `docs/openapi.json`, `ServiceA/OpenApi/BearerAndExamplesTransformer.cs` |
| 2 SOAP 1.1 and WSDL | `02-integration-smoke.log`, `docs/AvailabilityService.wsdl` |
| 3 gRPC and capacity | `02-integration-smoke.log`, `CapacityServiceTests.cs` |
| 4 WebSocket events | `02-integration-smoke.log`, `scripts/ws-client.ps1` |
| 5 Docker and Compose | `03-docker-images.log`, `04-compose-smoke.log` |
| 6 Kubernetes | `05-k8s-deploy.log`, `06-k8s-rolling-update.log`, `07-k8s-smoke.log` |
| 7a Jenkins pipeline | `Jenkinsfile` |
| 7b Jenkins build record | Owner-provided `10-jenkins-console.log` when supplied |


## Current source and dependency checks

- `dotnet build ServiceA/ServiceA.csproj -c Release`: PASS, zero warnings and errors.
- `dotnet build ServiceB/ServiceB.csproj -c Release`: PASS, zero warnings and errors.
- `dotnet test SCM-4223.Tests/SCM-4223.Tests.csproj -c Release --no-restore`: PASS, 10 passed, 0 failed, 0 skipped in the latest recorded run.
- Integration smoke: PASS for REST, JWT validation/roles, SOAP request and real SOAP Fault, multiple WebSocket subscribers and event lifecycle, capacity behavior, and ServiceB outage consistency.
- `dotnet list SCM-4223.Tests/SCM-4223.Tests.csproj package --vulnerable --include-transitive`: PASS, no vulnerable packages reported by NuGet.
- Central dependency versions are listed in `Directory.Packages.props` and README; they include the latest stable .NET 10-compatible packages selected for this assignment.
- Secret scan and `git diff --check`: PASS; no credentials or private keys found, and no whitespace errors.

## Docker restore diagnosis and image builds

The initial Docker build output showed `Determining projects to restore...` and little else because minimal restore verbosity buffers package activity. A diagnostic restore in a temporary .NET SDK 10 container showed successful NuGet v3 index and package requests, including the security-pinned Bcl package, followed by successful vulnerability metadata downloads. DNS resolution and HTTPS requests to `api.nuget.org` and the package flat-container endpoint returned successfully. There was no DNS, TLS, source configuration, package resolution, or certificate failure. The cold restore completed successfully after 3.03 minutes for ServiceA and 2.27 minutes for ServiceB, each with zero warnings and errors.

Commands:

- `docker build --progress=plain -t scm-4223-servicea:v1.4 -f ServiceA/Dockerfile .` — PASS; restore and publish succeeded.
- `docker build --progress=plain -t scm-4223-serviceb:v1.4 -f ServiceB/Dockerfile .` — PASS; restore and publish succeeded.
- `docker image inspect scm-4223-servicea:v1.4 scm-4223-serviceb:v1.4 --format "{{.RepoTags}} {{.Id}}"` after the full verification run — PASS. Final local manifest IDs: ServiceA `sha256:9e3c7b3c7dfc53cb1d0bbcde269de8d7455a72034e382bf7ba64be494c190855`; ServiceB `sha256:b33f9efb3d2d2abdb1125fe55b307b28964507bb5d9d6d19e5ec374a14a84467`.

## Docker Compose

Command: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/compose-smoke.ps1` — PASS on the final `v1.4` images.

- Compose rebuilt both services using the successfully restored Docker build layers and started both containers.
- ServiceA issued an Admin token.
- Real REST reservation for 2 units × 3 days succeeded; ServiceA called ServiceB over Compose gRPC and R1 capacity changed from 4243 to 4237.
- Both containers remained running; logs contained no unhandled service exception.
- Script stopped and removed only its isolated `scm4223-smoke` containers and network.

## Existing kind cluster

The kind cluster is reachable. The namespace and resources were created during evidence capture, but the local image state is the unresolved blocker: Pods remained `ErrImageNeverPull` for both Services in the recorded Kubernetes logs. `07-k8s-smoke.log` must not be treated as a passing Kubernetes smoke until a successful rerun is stored.

Recorded commands and state:

- `kind load docker-image scm-4223-servicea:v1.4 scm-4223-serviceb:v1.4 --name scm-4223` — image loading was attempted.
- `kubectl apply -f k8s.yaml` — namespace, Secret, Deployments, and Services were created during evidence capture.
- `kubectl rollout status ...` — BLOCKED by `ErrImageNeverPull` for both Pods.
- `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/kubernetes-smoke.ps1` — not passed until the cluster returns Ready Pods.

## Jenkins

- Jenkinsfile review: PASS after adding an explicit `checkout scm` stage, timestamps, and a post-rollout Kubernetes smoke stage. The pipeline has sequential restore/build, tests, local integration, Compose, image build, kind deployment/rollout, and Kubernetes smoke stages; failing `bat` commands fail their stage.
- Jenkins execution and private SCM authentication are owner-verified. The source pipeline also now restarts both Deployments after loading the unchanged `v1.4` tag. Preserve the real Jenkins Console Output and screenshots as manual evidence; do not commit credentials or tokens.

## Submission evidence still needed

## Unavailable or blocked evidence

- `08-soap-valid-and-fault.log` could not be rerun through the final shell state; the real SOAP success and Fault assertions are present in `02-integration-smoke.log`, but the full-envelope log remains manual evidence.
- `09-websocket-demo.log` was not generated; `scripts/ws-client.ps1` exists and the integration smoke demonstrated real create/update/cancel events on persistent WebSockets.
- The Kubernetes Pods remain blocked by `ErrImageNeverPull` in the local kind environment, so `07-k8s-smoke.log` was not produced successfully and the live Kubernetes smoke must be rerun after correcting node image visibility.
- Jenkins `10-jenkins-console.log` was not present and was not created.

## Manual evidence still needed

- Add the owner-provided Jenkins console text to `evidence/logs/10-jenkins-console.log` using **View as plain text** and the Jenkins job/build name/number in a header.
- Add Jenkins and Kubernetes/API screenshots to `evidence/screenshots/`.
- Re-run Jenkins after the final push and record the build commit hash that the owner verifies.
