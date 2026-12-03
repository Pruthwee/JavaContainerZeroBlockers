# ResortsLite — Deployment Guide

This document describes how to build, push, and deploy the **ResortsLite** Spring Boot 2.7.x (Java 8) application on **AWS EKS** (Elastic Kubernetes Service).

---

## Table of Contents

1. [Prerequisites and System Requirements](#1-prerequisites-and-system-requirements)
2. [Local Setup with Docker Compose](#2-local-setup-with-docker-compose)
3. [Building and Pushing the Container Image](#3-building-and-pushing-the-container-image)
4. [AWS EKS Prerequisites](#4-aws-eks-prerequisites)
5. [EKS Cluster Setup and kubectl Configuration](#5-eks-cluster-setup-and-kubectl-configuration)
6. [Kubernetes Deployment Walkthrough](#6-kubernetes-deployment-walkthrough)
7. [Configuration Management and Environment Variables](#7-configuration-management-and-environment-variables)
8. [Security Considerations and Best Practices](#8-security-considerations-and-best-practices)
9. [Java Notes](#9-java-notes)
10. [EKS Troubleshooting](#10-eks-troubleshooting)
11. [EKS Scaling and Management](#11-eks-scaling-and-management)

---

## 1. Prerequisites and System Requirements

### Local Development (Docker Compose)

| Tool | Minimum Version |
|---|---|
| Docker Engine | 20.10+ |
| Docker Compose | 2.0+ (v2 plugin) |
| Java | 8 (only needed if building outside Docker) |

### Deployment to AWS EKS

| Tool | Minimum Version |
|---|---|
| Docker | 20.10+ |
| AWS CLI | 2.0+ |
| kubectl | 1.24+ |
| eksctl | 0.149+ |

### IAM Permissions Required

The AWS user/role used for deployment must have permissions for:

- **ECR**: `AmazonEC2ContainerRegistryFullAccess` (or scoped `ecr:*` on the repository)
- **EKS**: `AmazonEKSClusterPolicy`, `AmazonEKSWorkerNodePolicy`, `AmazonEKS_CNI_Policy`, `AmazonEC2ContainerRegistryReadOnly`
- **EKS Cluster**: `eks:DescribeCluster`, `eks:ListClusters`
- **Load Balancer**: `iam:PassRole`, `elasticloadbalancing:*` (for the AWS Load Balancer Controller)

---

## 2. Local Setup with Docker Compose

The `docker-compose.yml` file defines a single service for the ResortsLite application.

### Required Environment Variables

Before running locally, set the following environment variables (the application reads them via `System.getenv`):

| Variable | Description | Default |
|---|---|---|
| `REDIS_HOST` | Redis (ElastiCache) hostname | `localhost` |
| `REDIS_PASSWORD` | Redis authentication password | *(none — must be set)* |
| `PAYMENT_API_URL` | Payment service endpoint | *(see application.properties)* |
| `APP_PORT` | Application server port | `8080` |
| `REDIS_PORT` | Redis port | `6379` |
| `REDIS_SSL` | Enable Redis SSL | `false` |
| `CACHE_TTL` | Redis cache TTL | `1h` |
| `REPORT_PATH` | Report output directory | `/app/reports` |
| `BACKUP_PATH` | Backup output directory | `/app/backups` |

### Running Locally

```bash
# Export required environment variables
export REDIS_HOST=localhost
export REDIS_PASSWORD=your-redis-password
export PAYMENT_API_URL=http://payment-svc.internal:9090/charge

# Start the application
docker-compose up --build

# The application will be available at http://localhost:8080
```

The H2 in-memory database is embedded in the application and starts automatically. The H2 console is available at `http://localhost:8080/h2-console`.

---

## 3. Building and Pushing the Container Image

### Using the Build Script (Recommended)

The `scripts/build-push.sh` (Linux/macOS) and `scripts/build-push.bat` (Windows) scripts automate the build and push process.

#### Linux / macOS

```bash
./scripts/build-push.sh
```

The script will:
1. Ask you to choose a registry: **AWS ECR** or **Docker Hub**.
2. Prompt for the registry-specific details (AWS region and account ID for ECR; Docker Hub credentials for Docker Hub).
3. Create the ECR repository if it doesn't exist (ECR path).
4. Ask for an image tag (defaults to `latest`).
5. Build the Docker image using the multi-stage `Dockerfile`.
6. Log in to the chosen registry and push the image.

#### Windows

```cmd
scripts\build-push.bat
```

The Windows script follows the same flow as the Linux version.

### Manual Build

```bash
# Build
docker build -f Dockerfile -t resortslite:latest .

# Push (example for ECR)
aws ecr get-login-password --region us-east-1 | docker login --username AWS --password-stdin 123456789012.dkr.ecr.us-east-1.amazonaws.com
docker tag resortslite:latest 123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest
docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/resortslite:latest
```

---

## 4. AWS EKS Prerequisites

### Required Tools

1. **AWS CLI** — Install from [aws.amazon.com/cli](https://aws.amazon.com/cli/). Verify with:
   ```bash
   aws --version
   ```

2. **kubectl** — The Kubernetes command-line tool. Install from [kubernetes.io/docs/tasks/tools](https://kubernetes.io/docs/tasks/tools/). Verify with:
   ```bash
   kubectl version --client
   ```

3. **eksctl** — The official AWS EKS command-line tool. Install from [eksctl.io](https://eksctl.io/). Verify with:
   ```bash
   eksctl version
   ```

### IAM Permissions

Ensure your AWS credentials (via `aws configure` or IAM role) have the permissions listed in [Section 1](#1-prerequisites-and-system-requirements).

---

## 5. EKS Cluster Setup and kubectl Configuration

### Creating an EKS Cluster (if you don't have one)

Use `eksctl` to create a cluster with a managed node group:

```bash
eksctl create cluster \
  --name resortslite-cluster \
  --region us-east-1 \
  --nodegroup-name resortslite-nodes \
  --node-type t3.medium \
  --nodes 2 \
  --nodes-max 4 \
  --managed
```

This command creates a VPC, an EKS control plane, and a managed node group. It may take 10–15 minutes.

### Configuring kubectl

```bash
aws eks update-kubeconfig --region us-east-1 --name resortslite-cluster
```

Verify the connection:

```bash
kubectl cluster-info
```

### Installing the AWS Load Balancer Controller

The Ingress resource uses the AWS Load Balancer Controller (ALB). Install it using the AWS Load Balancer Controller Helm chart or the official manifest:

```bash
# Add the eks Helm chart repository
helm repo add eks https://aws.github.io/eks-charts
helm repo update

# Install the controller
helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=resortslite-cluster \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set region=us-east-1 \
  --set vpcId=<your-vpc-id>
```

Refer to the [official AWS documentation](https://docs.aws.amazon.com/eks/latest/userguide/aws-load-balancer-controller.html) for full setup instructions.

---

## 6. Kubernetes Deployment Walkthrough

The deployment manifests live in the `kubernetes/` directory:

### `kubernetes/namespace.yaml`

Creates a dedicated namespace called `resortslite` for all application resources. All other manifests are deployed into this namespace.

### `kubernetes/deployment.yaml`

Defines a Kubernetes Deployment with:
- **2 replicas** for high availability.
- A single container named `resortslite` running the application JAR.
- The container port `8080` (from `server.port` in `application.properties`).
- **Environment variables** sourced from `{{PLACEHOLDER}}` tokens that the deploy script replaces at deployment time.
- **REDIS_PASSWORD** is not hardcoded — it is read from a Kubernetes Secret (`resortslite-secrets`) via `valueFrom.secretKeyRef`.
- **Resource requests and limits**: 250m CPU / 512Mi memory (requests), 500m CPU / 1Gi memory (limits).
- **Liveness and readiness probes** targeting the application's health endpoint at `/actuator/health` (Spring Boot Actuator, already present in the application via `spring-boot-starter-actuator`).

### `kubernetes/service.yaml`

Creates a `ClusterIP` Service that exposes the application internally on port 80, forwarding traffic to the container's port 8080. The service selector is `app: resortslite`.

### `kubernetes/ingress.yaml`

Creates an Ingress resource using the AWS Load Balancer Controller (ALB) annotations:
- `kubernetes.io/ingress.class: alb` — uses the ALB ingress class.
- `alb.ingress.kubernetes.io/scheme: internet-facing` — provisions a public ALB.
- The ingress routes traffic from `resortslite.example.com` to the `resortslite-service` on port 80.
- HTTPS is configured on port 443 with a certificate ARN placeholder (`{{CERTIFICATE_ARN}}`) that must be replaced before deployment.

---

## 7. Configuration Management and Environment Variables

The application reads its configuration from `application.properties` with environment variable overrides. The following environment variables are used by the application and must be provided to the container:

| Variable | Source | Description |
|---|---|---|
| `APP_PORT` | `application.properties` / `ReportService.java` | Application server port |
| `REDIS_HOST` | `application.properties` | Redis (ElastiCache) hostname |
| `REDIS_PORT` | `application.properties` | Redis port |
| `REDIS_PASSWORD` | `application.properties` | Redis authentication password (**credential**) |
| `REDIS_SSL` | `application.properties` | Enable Redis SSL |
| `CACHE_TTL` | `application.properties` | Redis cache time-to-live |
| `PAYMENT_API_URL` | `BookingService.java` | Payment service endpoint |
| `INVENTORY_API_URL` | `application.properties` | Inventory service endpoint |
| `NOTIFICATION_API_URL` | `application.properties` | Notification service endpoint |
| `REPORT_PATH` | `ReportService.java` | Report output directory |
| `BACKUP_PATH` | `ReportService.java` | Backup output directory |

### Secrets Management

The `REDIS_PASSWORD` is the only credential. It is stored in a Kubernetes Secret named `resortslite-secrets` and referenced via `secretKeyRef` in the deployment. The deploy script (`scripts/deploy-image.sh` or `scripts/deploy-image.bat`) prompts for the password (without echoing on Linux/macOS) and creates the secret before applying the deployment.

**Never** store credentials as plain text in deployment manifests, environment variable values, or configuration files.

### Providing Secrets to EKS

Before deploying, create the secret manually or let the deploy script do it:

```bash
kubectl create secret generic resortslite-secrets \
  -n resortslite \
  --from-literal=redis-password='your-redis-password'
```

For production, consider using **AWS Secrets Manager** with the **Secrets Store CSI Driver** to inject secrets as volumes or environment variables.

---

## 8. Security Considerations and Best Practices

### Container Security

- The Docker image uses a **multi-stage build**: the build stage uses `maven:3.8.6-openjdk-8-slim` to compile and package the JAR, and the runtime stage uses `amazoncorretto:8` (a minimal, security-maintained JRE).
- A **non-root user** (`appuser`) runs the application inside the container.
- **No package managers** are installed in the runtime stage (`no apt-get, yum, or apk`).
- JVM is tuned for containers with `-XX:+UseContainerSupport` and `-XX:MaxRAMPercentage=75.0`.
- The container image should be scanned for vulnerabilities before production use (e.g., with Trivy or Anchore).

### Network Security

- The application uses **plain HTTP** for internal service calls (payment, inventory, notification endpoints). In production, these should be replaced with HTTPS endpoints.
- The ALB ingress should enforce HTTPS with a valid TLS certificate (ACM).
- Network policies should restrict pod-to-pod and pod-to-service traffic.

### Application-Level Security (Known Issues — Not Fixed in This Job)

The following security issues exist in the application source but are **out of scope** for this containerization job:

- **Hardcoded database credentials** in `BookingService.java` (`sec-cred-001`).
- **SQL injection** via string concatenation in `BookingService.java` (`sql-inject-001`).
- **MD5 hashing** used for confirmation codes (`sec-weak-hash-001`).
- **Log4j 2.14.1** with CVE-2021-44228 (`CVE-2021-44228`).
- **commons-collections 3.2.1** with CVE-2015-6420 (`CVE-2015-6420`).

These should be addressed in a separate security remediation effort.

---

## 9. Java Notes

### Build System

- **Build tool**: Maven (pom.xml).
- **Java version**: Java 8 (`java.version` = `1.8`).
- **Spring Boot version**: 2.7.18.
- **Packaging**: JAR (Spring Boot fat JAR via `spring-boot-maven-plugin`).

### Dockerfile Build Stage

The build stage uses `maven:3.8.6-openjdk-8-slim`, which matches the project's Java 8 requirement. The Maven build runs `mvn dependency:go-offline` first (to cache dependencies), then `mvn clean package -DskipTests` to produce the JAR.

### Runtime Stage

The runtime stage uses `amazoncorretto:8` as specified for this job. The JAR is copied from the build stage and run with:

```
java $JAVA_OPTS -jar /app/resortslite.jar
```

JVM options: `-Xmx512m -Xms256m -XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0`

### Health Endpoint

The application already includes a health endpoint via Spring Boot Actuator:

- **Health endpoint**: `GET /actuator/health`
- **Liveness probe**: `GET /actuator/health/liveness` (enabled via `management.endpoint.health.probes.enabled=true`)
- **Readiness probe**: `GET /actuator/health/readiness`

These are used by the Kubernetes liveness and readiness probes in the deployment manifest. No health check was added — the application already had one.

### H2 In-Memory Database

The application uses an **H2 in-memory database** (`jdbc:h2:mem:resortdb`) for local development and testing. This is embedded in the application JAR and starts automatically. In production, this should be replaced with an external database (e.g., Amazon RDS) via the `SPRING_DATASOURCE_URL`, `SPRING_DATASOURCE_USERNAME`, and `SPRING_DATASOURCE_PASSWORD` environment variables. The H2 console is enabled for local development at `/h2-console`.

---

## 10. EKS Troubleshooting

### Pod Failures

```bash
# Check pod status
kubectl get pods -n resortslite

# Describe a failing pod
kubectl describe pod <pod-name> -n resortslite

# Check pod logs
kubectl logs <pod-name> -n resortslite

# Check previous pod logs (if crashed)
kubectl logs <pod-name> -n resortslite --previous
```

Common issues:
- **ImagePullBackOff**: Verify the image URI is correct and the ECR repository exists. Check ECR authentication.
- **CrashLoopBackOff**: Check application logs. Common causes include missing environment variables or database connection failures.
- **Pending pods**: Check resource quotas and node capacity. Verify the node group has sufficient resources.

### Service Issues

```bash
# Check service
kubectl get svc -n resortslite

# Describe service
kubectl describe svc resortslite-service -n resortslite

# Test connectivity from a debug pod
kubectl run debug --rm -it --image=curlimages/curl -- sh
# Inside the debug pod:
curl -v http://resortslite-service:80/actuator/health
```

### Ingress Problems

```bash
# Check ingress
kubectl get ingress -n resortslite

# Describe ingress
kubectl describe ingress resortslite-ingress -n resortslite

# Check the ALB
aws elbv2 describe-load-balancers --names <alb-name-from-ingress-output>
```

Common issues:
- **Ingress not assigning an address**: Ensure the AWS Load Balancer Controller is installed and running. Check the controller logs:
  ```bash
  kubectl logs -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller
  ```
- **404 or 502 from ALB**: Check the target group health. Verify the container port and health check path (`/actuator/health`).
- **Certificate errors**: Ensure the ACM certificate ARN is valid and in the same region as the EKS cluster.

---

## 11. EKS Scaling and Management

### Horizontal Pod Autoscaler (HPA)

Create an HPA to automatically scale the number of pods based on CPU utilization:

```bash
kubectl autoscale deployment resortslite \
  --cpu-percent=70 \
  --min=2 \
  --max=10 \
  -n resortslite
```

Check HPA status:

```bash
kubectl get hpa -n resortslite
```

### Rolling Updates

To deploy a new image version, update the image in the deployment:

```bash
kubectl set image deployment/resortslite \
  resortslite=<new-image-uri> \
  -n resortslite
```

Monitor the rollout:

```bash
kubectl rollout status deployment/resortslite -n resortslite
```

### Rollbacks

If a deployment fails, roll back to the previous revision:

```bash
kubectl rollout undo deployment/resortslite -n resortslite
```

To roll back to a specific revision:

```bash
kubectl rollout history deployment/resortslite -n resortslite
kubectl rollout undo deployment/resortslite --to-revision=<revision-number> -n resortslite
```

### Manual Scaling

Scale the deployment manually:

```bash
kubectl scale deployment resortslite --replicas=3 -n resortslite
```

### Viewing Resources

```bash
# All resources in the namespace
kubectl get all -n resortslite

# Detailed resource usage
kubectl top pods -n resortslite
kubectl top nodes
```
