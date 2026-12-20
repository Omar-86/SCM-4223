# SCM-4223 — Equipment Rental Microservices

Individual Software Configuration Management assignment. The solution has two independently runnable .NET 10 services: ServiceA owns rental transactions and exposes REST, SOAP 1.1, and WebSocket interfaces; ServiceB owns resource capacity and exposes gRPC.

## Assignment configuration

See [`assignment-config.json`](assignment-config.json).

| Resource | Initial capacity |
| --- | ---: |
| 4223-R1 | 4243 |
| 4223-R2 | 4248 |
| 4223-R3 | 4253 |

Credits equal `quantity × days`. Quantity must be positive and rental duration must be 1–4 days. ServiceA reserves, adjusts, and releases credits through ServiceB. Data is in memory and resets when a service restarts; the Admin reset endpoint resets both services.

## Prerequisites and dependencies

- .NET SDK 10
- Docker Desktop with Compose
- Kubernetes `kubectl` and a local `kind` cluster for deployment
- Jenkins with Windows agents, Docker, `kind`, and `kubectl` for the committed pipeline

Package versions are centrally managed in [`Directory.Packages.props`](Directory.Packages.props). Main packages: CoreWCF.Http/CoreWCF.Primitives 1.9.2, Google.Protobuf 3.37.1, Grpc.Net.Client 2.85.0, Grpc.Tools 2.86.0, Grpc.AspNetCore 2.85.0, Microsoft.AspNetCore.OpenApi 10.0.16, Microsoft.AspNetCore.Authentication.JwtBearer 10.0.16, Microsoft.AspNetCore.WebUtilities 10.0.16, Microsoft.Bcl.Cryptography 10.0.16, Swashbuckle.AspNetCore.SwaggerUI 11.0.1, coverlet.collector 10.1.1, Microsoft.NET.Test.Sdk 18.13.0, xUnit 2.9.3, and xUnit runner visualstudio 4.0.2.

## Runtime secrets

Provide secrets through the process environment; do not commit them. `Jwt__Secret` must be a base64-encoded key with sufficient entropy. Example PowerShell setup for a local session:

```powershell
$env:Jwt__Secret = [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
$env:Jwt__Issuer = 'SCM-4223'
$env:Jwt__Audience = 'SCM-4223-Clients'
$env:Admin__Username = 'admin'
$env:Admin__Password = 'replace-with-a-local-dummy-password'
$env:User__Username = 'user'
$env:User__Password = 'replace-with-a-local-dummy-password'
$env:CapacityService__Address = 'http://localhost:5228'
```

For Kubernetes, create the `scm-4223-secrets` Secret with keys `jwt-secret`, `admin-password`, and `user-password` before applying the manifest. Use dummy credentials for local coursework and do not put secret values in shell history or logs.

## Run locally

Start ServiceB in one terminal, then ServiceA in another. Set the shared authentication variables above in both shells; ServiceA also needs `CapacityService__Address`.

```powershell
dotnet run --project ServiceB/ServiceB.csproj --urls http://localhost:5228
dotnet run --project ServiceA/ServiceA.csproj --urls http://localhost:5126
```

OpenAPI is served at `http://localhost:5126/openapi/v1.json`. Swagger UI is at `http://localhost:5126/swagger` and reads that OpenAPI document. The verified export is [`docs/openapi.json`](docs/openapi.json). In Swagger UI, select **Authorize**, enter `Bearer <access-token>` or the token value without a second `Bearer` prefix, and execute protected API calls. SOAP WSDL is at `http://localhost:5126/AvailabilityService.svc?wsdl`; the repository copy is [`docs/AvailabilityService.wsdl`](docs/AvailabilityService.wsdl). SOAP and gRPC are intended for isolated local use; do not expose them publicly.

### REST examples

Get a token from `/auth/token` with a configured account, then send it as a Bearer token:

```powershell
$tokenResponse = Invoke-RestMethod http://localhost:5126/auth/token -Method Post -ContentType 'application/json' -Body '{"username":"user","password":"replace-with-a-local-dummy-password"}'
$headers = @{ Authorization = "Bearer $($tokenResponse.accessToken)" }
Invoke-RestMethod http://localhost:5126/transactions -Method Post -Headers $headers -ContentType 'application/json' -Body '{"resourceId":"4223-R1","quantity":2,"days":3}'
Invoke-RestMethod http://localhost:5126/transactions -Headers $headers
```

The create example reserves 6 credits. GET by ID and creation are available to authenticated users; PUT, DELETE, and `/admin/reset` require an Admin token. See [`ServiceA/ServiceA.http`](ServiceA/ServiceA.http) for additional requests.

### SOAP examples

With ServiceA and ServiceB running, submit the valid request in [`soap-valid-request.xml`](soap-valid-request.xml) or invalid-resource request in [`soap-fault-request.xml`](soap-fault-request.xml) to `http://localhost:5126/AvailabilityService.svc` with `Content-Type: text/xml; charset=utf-8` and `SOAPAction: "http://tempuri.org/IAvailabilitySoapService/GetAvailability"`. The invalid request should return a SOAP Fault envelope. Verify the response body, not only its HTTP status.

### WebSocket

Connect to `ws://localhost:5126/ws` with an Authorization Bearer JWT header, then send `{"type":"subscribe","resourceId":"4223-R2"}`. The server acknowledges a valid subscription and sends transaction events after successful REST create, update, and cancel operations while that connection remains open. Events include `transactionId`, `resourceId`, `eventType`, and `remainingCapacity`.

For a persistent demo client, run one terminal:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/ws-client.ps1 -Token '<dummy-session-token>' -ResourceId '4223-R1'
```

Run REST create, update, and cancel operations in another terminal using the same Admin/User token. The client stays on the same WebSocket connection, prints the subscription acknowledgement and UTC-timestamped events, and warns about validation errors. `-BaseUrl` defaults to `http://localhost:5126`.

## Sources of external code and AI assistance

- NuGet dependencies and exact versions are listed centrally in [`Directory.Packages.props`](Directory.Packages.props) and in the prerequisite section above. These include Microsoft ASP.NET Core/OpenAPI and JWT packages, CoreWCF, Google Protobuf/gRPC, Grpc.AspNetCore, Swashbuckle Swagger UI, and xUnit/coverage packages.
- Official Microsoft ASP.NET Core documentation and samples were used for minimal APIs, OpenAPI document/operation transformers, JWT bearer authentication, WebSockets, Docker, and health probes.
- Official Microsoft CoreWCF documentation and service metadata examples were used for SOAP 1.1 metadata and `AvailabilityService.svc`.
- Official Microsoft gRPC for .NET documentation was used for ASP.NET Core gRPC services, clients, and the gRPC project file setup.
- GitHub Copilot and other AI coding assistants were used to help write parts of the implementation, tests, scripts, and documentation. The repository owner reviewed and ran the resulting code and evidence before submission.

## Evidence index

| Evidence | Assignment purpose |
| --- | --- |
| [`evidence/logs/`](evidence/logs/) | Labelled command/build/integration/deployment/API/security evidence logs |
| [`evidence/verification.md`](evidence/verification.md) | Verification summary and assignment-task-to-evidence mapping |
| [`docs/openapi.json`](docs/openapi.json) | Verified OpenAPI export |
| [`docs/AvailabilityService.wsdl`](docs/AvailabilityService.wsdl) | Live SOAP 1.1 WSDL export |
| [`evidence/screenshots/`](evidence/screenshots/) | Manual deployment/API/pipeline screenshots |
| [`evidence/logs/10-jenkins-console.log`](evidence/logs/10-jenkins-console.log) | Owner-provided Jenkins Console Output; no fake entry is created here |

## Docker Compose

Set `JWT_SECRET`, `ADMIN_PASSWORD`, and `USER_PASSWORD` in the environment, then run:

```powershell
docker compose up --build
```

ServiceA is bound to host loopback at port 5126. ServiceB's gRPC port remains on the Compose network and is not published on the host.

Run `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/compose-smoke.ps1` to build and start an isolated Compose project with temporary dummy credentials, verify a REST reservation changes ServiceB capacity through gRPC, inspect runtime logs, and stop only the containers it started. It uses a dedicated Compose project/network and refuses to touch matching containers if they already exist.

## Tests and verification

Run the complete committed automated suite and both service builds:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify.ps1
```

`verify.ps1` also starts isolated local instances and checks authenticated REST, role restrictions, missing/invalid/expired/signature/issuer/audience JWT rejection, OpenAPI availability, SOAP success and the SOAP Fault body, capacity rollback, gRPC outage behavior, and WebSocket create/update/cancel events for multiple subscribers on persistent connections. It uses temporary dummy credentials and removes its temporary service logs on exit.

Or run only xUnit:

```powershell
dotnet test SCM-4223.Tests/SCM-4223.Tests.csproj -c Release
```

The xUnit suite covers credit calculation and ServiceB reservation, adjustment, release, duplicate reservation/release, insufficient capacity, and unchanged capacity after rejected operations. The integration smoke script covers REST/JWT roles, SOAP wire responses, and WebSocket notifications against real local service processes.

See [`evidence/verification.md`](evidence/verification.md) for the latest local verification results and checks that still need an external environment.

## Kubernetes and kind

Create namespace and Secret, then build and load the image tags expected by [`k8s.yaml`](k8s.yaml):

```powershell
kubectl create namespace scm-4223 --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret generic scm-4223-secrets -n scm-4223 --from-literal=jwt-secret="$env:Jwt__Secret" --from-literal=admin-password="$env:Admin__Password" --from-literal=user-password="$env:User__Password"
docker build -t scm-4223-serviceb:v1.4 -f ServiceB/Dockerfile .
docker build -t scm-4223-servicea:v1.4 -f ServiceA/Dockerfile .
kind load docker-image scm-4223-serviceb:v1.4 scm-4223-servicea:v1.4 --name scm-4223
kubectl apply -f k8s.yaml
kubectl rollout status deployment/serviceb -n scm-4223
kubectl rollout status deployment/servicea -n scm-4223
```

The Kubernetes Services are cluster-internal. ServiceA has HTTP liveness and gRPC-backed readiness probes; ServiceB has TCP liveness/readiness probes. Use `kubectl port-forward` for local API/SOAP testing. The gRPC address from ServiceA to ServiceB is `http://serviceb:5228`. After deployment, run `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/kubernetes-smoke.ps1`. It uses the existing Kubernetes Secret in memory and refuses mutations unless there are no current transactions and R1 is at initial capacity. For repeat deployments, update images with the Jenkins pipeline or `kubectl set image` and verify rollout status.

## Jenkins pipeline

The root [`Jenkinsfile`](Jenkinsfile) explicitly checks out `scm`, restores and builds both services, runs xUnit and local integration/Compose smoke checks, builds version-tagged images, loads and deploys them to the existing `scm-4223` kind cluster, waits for both rollouts, and runs the Kubernetes smoke suite. Each critical command fails the pipeline on a nonzero exit code. TRX output is archived when present.

For a private GitHub repository, create a Jenkins credential with read-only repository access, then in Jenkins choose **New Item → Pipeline → Pipeline script from SCM → Git**. Set Repository URL to `https://github.com/Omar-86/SCM-4223.git`, select that credential, set the branch specifier to the branch you intend to build (for example `*/main` if that is the repository's default branch), and set Script Path to `Jenkinsfile`. Save and run **Build Now**. The credential value must stay in Jenkins Credentials; do not put it in this repository. The Windows agent needs .NET SDK 10, Docker Desktop access, `kind`, `kubectl`, and a kubeconfig for the existing cluster and namespace. Jenkins must also be able to access the cluster's `scm-4223-secrets` Secret. The owner has successfully run this Pipeline-from-SCM job; keep `Jenkinsfile` in SCM and treat the `Console Output` plus `evidence/logs/10-jenkins-console.log` as the build record. The Deploy to kind stage loads `v1.4`, restarts both Deployments to force fresh Pods for the unchanged tag, and waits for both rollouts.

## Latest local verification

On 2026-12-15, both current `v1.4` images built successfully from the workspace. Cold Docker SDK restores took 3.03 minutes for ServiceA and 2.27 minutes for ServiceB; both completed with zero warnings and errors. The delay was package download/restore time, not a DNS, TLS, NuGet source, or package-resolution failure. A Compose run using those images passed a real REST reservation through gRPC and was cleanly stopped. The same images were loaded into the existing kind cluster, the deployments were restarted, and both readiness/rollout checks and the Kubernetes REST, SOAP, WebSocket, and gRPC-backed availability smoke checks passed. See [`evidence/verification.md`](evidence/verification.md) for commands and exact results.

## Limitations and remaining actions

- Transactions and reservations are in-memory and intended for one replica per service.
- Capture screenshots and add the real owner Jenkins console text to `evidence/logs/10-jenkins-console.log`; do not commit credentials or tokens in that evidence.
- Re-run the Jenkins job after the final push and record the resulting commit hash in the verification record.
- Jenkins deployment assumes the `scm-4223` kind cluster and Kubernetes Secret already exist on its agent.
