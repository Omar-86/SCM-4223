# Verification record

Date: 2026-12-20
Commit: 6b3bc9c682e2c51cdac97b2b8f5253d390f9e6a3

## Evidence index

| Evidence | Assignment purpose |
| --- | --- |
| `01-build-and-xunit.log` | Release builds and xUnit results |
| `02-integration-smoke.log` | REST, JWT, SOAP, WebSocket, capacity, and gRPC-outage checks |
| `03-docker-images.log` | ServiceA and ServiceB v1.4 Docker image builds |
| `04-compose-smoke.log` | Docker Compose smoke test |
| `05-k8s-deploy.log` | Kubernetes Deployments, Pods, and Services on kind |
| `06-k8s-rolling-update.log` | Old Pod termination and new Pod startup |
| `07-k8s-smoke.log` | Kubernetes REST, SOAP, WebSocket, and gRPC smoke checks |
| `08-soap-valid-and-fault.log` | SOAP valid response and SOAP Fault envelopes |
| `09-websocket-demo.log` | Create, update, and cancel WebSocket events |
| `11-openapi-swagger-check.log` | Swagger UI and OpenAPI bearer-scheme check |

Supporting artifacts:

- `docs/openapi.json`
- `docs/AvailabilityService.wsdl`
- `Jenkinsfile`
- `scripts/ws-client.ps1`
- `ServiceA/OpenApi/BearerAndExamplesTransformer.cs`

## Verified results

- Release builds for ServiceA and ServiceB passed.
- The latest recorded xUnit run passed 10 tests, with 0 failures.
- Both ServiceA and ServiceB v1.4 Docker images were built; the Compose smoke passed.
- The kind cluster deployment uses one Ready replica for both Services on v1.4.
- The rolling-update log shows Pending and ContainerCreating Pods, followed by Running Ready replacements and old Pods terminating.
- Kubernetes smoke passed REST, SOAP, WebSocket, gRPC availability, cleanup, and restart-count checks.
- SOAP valid and invalid-resource requests were captured with HTTP 200 and a real SOAP Fault response.
- The WebSocket demo recorded `created`, `updated`, and `cancelled` events for one open connection.
- `/swagger` and `/swagger-ui/index.html` returned HTTP 200; `/openapi/v1.json` contained the Bearer security scheme.

## Manual evidence still needed

- `evidence/logs/10-jenkins-console.log` is missing. Jenkins console output should be added by the owner using Console Output -> View as plain text.
- Jenkins and Kubernetes/API screenshots should be stored in `evidence/screenshots/`.
- Run Jenkins once more after the final push and record the resulting commit hash.
