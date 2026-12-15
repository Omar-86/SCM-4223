# Verification record

Date: 2026-12-15

## Current source and dependency checks

- `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify.ps1`: PASS end to end after the Docker package cache was warm. Local builds, seven xUnit tests, local process integration, Docker image builds, and Compose smoke all completed successfully.
- ServiceA and ServiceB Release builds: PASS, zero warnings and errors.
- xUnit: PASS, 7 passed, 0 failed, 0 skipped.
- Integration smoke: PASS for REST, JWT validation/roles, SOAP request and real SOAP Fault, multiple WebSocket subscribers and event lifecycle, capacity behavior, and ServiceB outage consistency.
- `dotnet list SCM-4223.Tests/SCM-4223.Tests.csproj package --vulnerable --include-transitive`: PASS, no vulnerable packages reported by NuGet.
- Central transitive pins resolve `Microsoft.AspNetCore.WebUtilities 2.3.14` and `Microsoft.Bcl.Cryptography 10.0.16`.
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

Before loading/restarting, the live cluster was inspected: zero transactions, R1 4243, R2 4248, R3 4253. The existing `scm-4223` cluster and namespace were preserved.

Commands:

- `kind load docker-image scm-4223-servicea:v1.4 scm-4223-serviceb:v1.4 --name scm-4223` — PASS.
- `kubectl apply -f k8s.yaml` — PASS; resources were already configured with the same image tags.
- `kubectl rollout restart deployment/servicea deployment/serviceb -n scm-4223` and both `kubectl rollout status` checks — PASS. Restart was necessary because reusing the immutable `v1.4` tag does not itself change the Deployment template.
- Final Deployments: ServiceA and ServiceB each `1/1` ready, `1` updated replica, image tags `scm-4223-servicea:v1.4` and `scm-4223-serviceb:v1.4`.
- After the final full verification rebuilt the `v1.4` tags, both images were loaded into kind again and both Deployments restarted. Final Pods were Running, Ready, zero restarts. Runtime image config IDs were ServiceA `sha256:212d19f147c4949dd993c906945fcf820ba4d2844d35653a1ce3b11ffcde8a2c` and ServiceB `sha256:1696635e7fdbf432b6b8e1cba33bd86612190a5c104f87ec520814c1d379abc3`, matching the final image build outputs loaded into kind.
- `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/kubernetes-smoke.ps1` — PASS: Admin/User authentication, gRPC-backed availability, authenticated WebSocket subscription and event delivery, REST create/cancel, SOAP availability reflecting the reservation, and cleanup to zero transactions and initial R1 capacity.

## Jenkins

- Jenkinsfile review: PASS after adding an explicit `checkout scm` stage, timestamps, and a post-rollout Kubernetes smoke stage. The pipeline has sequential restore/build, tests, local integration, Compose, image build, kind deployment/rollout, and Kubernetes smoke stages; failing `bat` commands fail their stage.
- Jenkins execution, Git checkout, and private SCM authentication: NOT VERIFIED. The local Jenkins endpoint returned HTTP 403 without an authenticated session. No credentials were guessed, exposed, or bypassed. Configure the authenticated Pipeline-from-SCM job as described in README, then run it and retain its console output.

## Submission evidence still needed

Capture any screenshots and Jenkins console output required by the course from the authenticated job/demo. Do not include tokens, passwords, or Kubernetes Secret values.
