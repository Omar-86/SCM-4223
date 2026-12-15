# SCM-4223 — Equipment Rental Microservices

## 1. Project Overview

An Equipment Rental Management System implemented using a microservices architecture.

The system consists of two services:

- **ServiceA:** Handles rental transactions, REST APIs, authentication, WebSocket notifications, and SOAP availability requests.
- **ServiceB:** Manages resource capacity through gRPC communication.

## 2. Business Rules

- Resource IDs: `4223-R1`, `4223-R2`, `4223-R3`.
- Initial capacities:
  - `4223-R1`: 4243
  - `4223-R2`: 4248
  - `4223-R3`: 4253
- Rental duration must be between 1 and 4 days.
- Quantity must be greater than zero.
- Required credits are calculated as:

  `Credits = Quantity × Days`

- A transaction must not exceed the available resource capacity.
- Capacity must be restored when a transaction is cancelled.

## 3. Architecture

| Component  | Responsibility                          |
| ---------- | --------------------------------------- |
| ServiceA   | REST API, JWT, SOAP, WebSocket          |
| ServiceB   | Resource capacity management            |
| gRPC       | Internal communication between services |
| Docker     | Containerization                        |
| Kubernetes | Deployment and orchestration            |
| Jenkins    | Build, test, and deployment pipeline    |
| xUnit      | Automated testing                       |

## 4. Technologies

- C# / .NET 10
- ASP.NET Core
- REST API
- gRPC / Protocol Buffers
- SOAP 1.1 / WSDL
- WebSockets
- JWT Authentication
- Docker
- Kubernetes (kind)
- Jenkins
- xUnit

## 5. Project Structure

```text
SCM-4223/
├── ServiceA/
│   ├── Auth/
│   ├── Models/
│   ├── Protos/
│   ├── Services/
│   ├── Soap/
│   └── Dockerfile
├── ServiceB/
│   ├── Protos/
│   ├── Services/
│   └── Dockerfile
├── SCM-4223.Tests/
├── Directory.Packages.props
├── compose.yaml
├── k8s.yaml
├── soap-fault-request.xml
└── .gitignore
```

## 6. Configuration and Security

The application uses environment variables for sensitive configuration.

Required configuration includes:

- `Jwt__Secret`
- `Jwt__Issuer`
- `Jwt__Audience`
- `Admin__Username`
- `Admin__Password`
- `User__Username`
- `User__Password`

Do not commit real credentials, JWT secrets, or `.env` files.

Kubernetes credentials are supplied through the `scm-4223-secrets` Secret.

## 7. Running the Tests

From the project root:

```powershell
dotnet restore SCM-4223.Tests/SCM-4223.Tests.csproj
dotnet test SCM-4223.Tests/SCM-4223.Tests.csproj
```

## 8. Docker

Build the images from the project root:

```powershell
docker build -t scm-4223-serviceb:v1.2 -f ServiceB/Dockerfile .
docker build -t scm-4223-servicea:v1.2 -f ServiceA/Dockerfile .
```

Docker Compose configuration is available in `compose.yaml`. Set the required environment variables before starting the containers.

## 9. Kubernetes Deployment

The Kubernetes manifests are available in `k8s.yaml`.

The application uses:

- Namespace: `scm-4223`
- ServiceA port: `5126`
- ServiceB gRPC port: `5228`
- Internal ServiceB address: `http://serviceb:5228`

Apply the manifests:

```powershell
kubectl apply -f k8s.yaml
```

Check deployment status:

```powershell
kubectl get deployments,pods,services -n scm-4223
```

## 10. API Endpoints

| Method    | Endpoint                        | Description                         |
| --------- | ------------------------------- | ----------------------------------- |
| POST      | `/auth/token`                   | Generate JWT                        |
| GET       | `/transactions`                 | List transactions                   |
| GET       | `/transactions/{id}`            | Get transaction                     |
| POST      | `/transactions`                 | Create transaction                  |
| PUT       | `/transactions/{id}`            | Update transaction (Admin)          |
| DELETE    | `/transactions/{id}`            | Cancel transaction (Admin)          |
| GET       | `/availability/{resourceId}`    | Check resource availability         |
| GET       | `/AvailabilityService.svc?wsdl` | SOAP WSDL                           |
| WebSocket | `/ws`                           | Subscribe to resource notifications |

Protected endpoints require a valid JWT token.

## 11. CI/CD

The project uses Jenkins to automate:

1. Build both services.
2. Run automated tests.
3. Build Docker images.
4. Load images into the local Kubernetes cluster.
5. Update Kubernetes deployments.
6. Verify deployment rollouts.

The pipeline and its Git-based execution configuration should be maintained with the project repository.

## 12. Repository

GitHub: https://github.com/Omar-86/SCM-4223
